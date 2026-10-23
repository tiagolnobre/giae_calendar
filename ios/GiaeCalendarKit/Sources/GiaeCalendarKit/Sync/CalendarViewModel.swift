import Foundation
import Observation

/// Builds the `SyncEngine` the view model refreshes with.
///
/// A wrapper rather than a bare closure parameter, because injecting the GIAE
/// transport for tests means the client factory has to be built inside the
/// closure where it can capture the mock.
public struct SyncEngineFactory: Sendable {
    private let make: @Sendable (any MealStore) -> SyncEngine

    /// Defaults to a plain engine that talks to GIAE over `URLSession`.
    public init(_ make: @escaping @Sendable (any MealStore) -> SyncEngine = { store in
        SyncEngine(store: store)
    }) {
        self.make = make
    }

    public func engine(for store: any MealStore) -> SyncEngine {
        make(store)
    }
}

/// Drives the calendar screen: child selection, the displayed month, the day
/// grid, the selected day's menus and the balance.
///
/// Lives in the kit rather than the app target so the interaction rules stay
/// unit-testable; the SwiftUI views are thin wrappers over this.
@MainActor
@Observable
public final class CalendarViewModel {
    public enum LoadState: Sendable, Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    // MARK: - State

    public private(set) var children: [ChildSummary] = []
    public private(set) var selectedChildID: UUID?
    public private(set) var month: MonthWindow
    public private(set) var weeks: [[CalendarDay]] = []
    public private(set) var balanceCents: Int?
    public private(set) var selectedDay: CalendarDay?
    public private(set) var selectedDayDetails: [MealDetail] = []
    /// Today's menus, shown above the grid like the Rails `@today_details`
    /// card. Independent of the displayed month, as in the Rails controller.
    public private(set) var todayDetails: [MealDetail] = []
    public private(set) var state: LoadState = .idle
    public private(set) var warnings: [String] = []
    public private(set) var isRefreshing = false
    public private(set) var lastRefreshedAt: Date?

    public var selectedChild: ChildSummary? {
        children.first { $0.id == selectedChildID }
    }

    public var balanceText: String? {
        balanceCents.map(BalanceFormatter.string(cents:))
    }

    public var unreadCount: Int {
        selectedChild?.unreadNotificationCount ?? 0
    }

    /// "Updated 2 minutes ago", or nil when the child has never refreshed.
    public var lastRefreshText: String? {
        guard let lastRefreshedAt else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.unitsStyle = .full
        return "Updated \(formatter.localizedString(for: lastRefreshedAt, relativeTo: Date()))"
    }

    // MARK: - Dependencies

    private let store: any MealStore
    private let directory: any ChildDirectory
    private let credentials: any CredentialStore
    private let syncEngineFactory: SyncEngineFactory
    private let builder: CalendarMonthBuilder
    private let now: @Sendable () -> Date

    public init(
        store: any MealStore,
        directory: any ChildDirectory,
        credentials: any CredentialStore,
        syncEngineFactory: SyncEngineFactory = SyncEngineFactory(),
        builder: CalendarMonthBuilder = CalendarMonthBuilder(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.directory = directory
        self.credentials = credentials
        self.syncEngineFactory = syncEngineFactory
        self.builder = builder
        self.now = now
        self.month = MonthWindow(date: now())
    }

    // MARK: - Loading

    /// Reads the stored month for the selected child, then selects the child if
    /// none is chosen. Cached data shows immediately; the network is not on this
    /// path, matching the Rails page render.
    public func load() async {
        state = .loading
        do {
            children = try await directory.allChildren()
            if let selectedChildID, children.contains(where: { $0.id == selectedChildID }) {
                // Keep the current selection.
            } else {
                selectedChildID = children.first?.id
            }
            await reloadMonth()
            state = .loaded
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    public func selectChild(_ childID: UUID) async {
        guard selectedChildID != childID else { return }
        selectedChildID = childID
        selectedDay = nil
        selectedDayDetails = []
        balanceCents = nil
        await reloadMonth()
    }

    /// Steps the grid and reloads that month's stored tickets.
    public func moveMonth(by offset: Int) async {
        month = month.adding(months: offset)
        await reloadMonth()
    }

    public func goToToday() async {
        month = MonthWindow(date: now())
        await reloadMonth()
    }

    public func selectDay(_ day: CalendarDay) async {
        guard day.isInMonth else { return }
        selectedDay = day
        guard let childID = selectedChildID else {
            selectedDayDetails = []
            return
        }
        selectedDayDetails = (try? await store.details(for: childID, on: day.date)) ?? []
    }

    public func clearSelection() {
        selectedDay = nil
        selectedDayDetails = []
    }

    private func reloadMonth() async {
        guard let childID = selectedChildID else {
            weeks = []
            todayDetails = []
            balanceCents = nil
            return
        }
        do {
            let tickets = try await store.tickets(for: childID, in: month)
            weeks = builder.buildWeeks(month: month, tickets: tickets, today: now())
            todayDetails = (try? await store.details(for: childID, on: now())) ?? []
            balanceCents = try await store.latestBalance(for: childID)
            // The child row is the single source for the timestamp, so read it
            // from the list already loaded rather than querying again.
            lastRefreshedAt = children.first { $0.id == childID }?.lastRefreshedAt
        } catch {
            weeks = []
            state = .failed(error.localizedDescription)
        }
    }

    // MARK: - Refreshing

    /// Pull-to-refresh for the selected child. Reuses `GiaeCredentials` from the
    /// Keychain, so a PIN is never held in view state.
    @discardableResult
    public func refresh() async -> Bool {
        guard let childID = selectedChildID, !isRefreshing else { return false }

        isRefreshing = true
        defer { isRefreshing = false }

        do {
            guard let summary = children.first(where: { $0.id == childID }) else { return false }
            guard let credentials = try await credentials.load(for: summary.credentialID) else {
                state = .failed("No GIAE credentials saved for \(summary.displayName).")
                return false
            }

            let engine = syncEngineFactory.engine(for: store)
            let result = try await engine.refresh(childID: childID, credentials: credentials)

            warnings = result.warnings
            // Reload the child rows first: the refresh wrote a new
            // `lastRefreshedAt`, and the month reload reads it from there.
            children = try await directory.allChildren()
            await reloadMonth()
            if let selected = selectedDay {
                await selectDay(selected)
            }
            // Rails notifies the user after a completed refresh.
            if let notifying = directory as? any RefreshNotifying {
                try? await notifying.addRefreshNotification(for: childID)
            }
            return true
        } catch let error as GiaeError {
            state = .failed(error.userMessage)
            return false
        } catch {
            state = .failed(error.localizedDescription)
            return false
        }
    }

    /// Refreshes every child whose nightly refresh has come due.
    ///
    /// This is the half of the nightly refresh that actually happens: iOS gives
    /// no promise about when a `BGAppRefreshTask` runs, or that it runs at all,
    /// so the app also catches up on foreground. Returns the number of children
    /// refreshed, for the background task's success result.
    @discardableResult
    public func refreshOverdueChildren(
        now: Date = Date(),
        defaults: UserDefaults = .standard,
        calendar: Calendar = GiaeClient.defaultCalendar
    ) async -> Int {
        guard AppSettings.nightlyRefreshEnabled(defaults: defaults) else { return 0 }
        let minutes = AppSettings.nightlyMinutes(defaults: defaults)

        var refreshed = 0
        for child in children {
            let isDue = NightlyRefreshSchedule.isOverdue(
                now: now,
                lastRefreshedAt: child.lastRefreshedAt,
                enabled: true,
                minutesFromMidnight: minutes,
                calendar: calendar
            )
            guard isDue else { continue }
            if await refreshOneChild(child) { refreshed += 1 }
        }

        if refreshed > 0 { await reloadMonth() }
        return refreshed
    }

    /// Refreshes every child regardless of schedule, for the background task.
    @discardableResult
    public func refreshAllChildren() async -> Int {
        var refreshed = 0
        for child in children {
            if await refreshOneChild(child) { refreshed += 1 }
        }
        if refreshed > 0 {
            if let reloaded = try? await directory.allChildren() { children = reloaded }
            await reloadMonth()
        }
        return refreshed
    }

    /// One child's refresh without touching the selection or the error state,
    /// because a background pass over several children should not be reported as
    /// a failure of whichever one happens to be on screen.
    private func refreshOneChild(_ child: ChildSummary) async -> Bool {
        guard let credentials = try? await credentials.load(for: child.credentialID) else {
            return false
        }
        let engine = syncEngineFactory.engine(for: store)
        _ = try? await engine.refresh(childID: child.id, credentials: credentials)
        return true
    }

    // MARK: - Children

    public func addChild(displayName: String, credentials giae: GiaeCredentials) async throws {
        let credentialID = UUID()
        // The Keychain write comes first: a child row without credentials would
        // fail on every refresh with no way to recover.
        try await credentials.save(giae, for: credentialID)
        do {
            _ = try await directory.addChild(
                displayName: displayName.isEmpty
                    ? ChildSummary.fallbackName(cardNumber: giae.username, index: children.count)
                    : displayName,
                credentialID: credentialID,
                schoolName: nil,
                schoolCode: giae.schoolCode,
                sortIndex: children.count
            )
        } catch {
            try? await credentials.delete(for: credentialID)
            throw error
        }
        await load()
    }

    public func removeChild(_ childID: UUID) async throws {
        guard let summary = children.first(where: { $0.id == childID }) else { return }
        try await directory.deleteChild(id: childID)
        try? await credentials.delete(for: summary.credentialID)
        await load()
    }

    public func markNotificationsRead() async {
        guard let childID = selectedChildID else { return }
        try? await directory.markNotificationsRead(for: childID)
        children = (try? await directory.allChildren()) ?? children
    }
}

/// Lets the view model post the "Refresh Complete" notification the Rails
/// `NotificationService` writes, without depending on the SwiftData type.
public protocol RefreshNotifying: Sendable {
    func addRefreshNotification(for childID: UUID) async throws
}

extension SwiftDataChildDirectory: RefreshNotifying {
    public func addRefreshNotification(for childID: UUID) async throws {
        try addNotification(
            title: "Refresh Complete",
            body: "Your meal tickets have been updated",
            for: childID
        )
    }
}
