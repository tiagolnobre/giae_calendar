import Foundation

/// Dictionary-backed `MealStore` for tests, previews and the sync engine's
/// failure-path coverage. Also the reference for the upsert rules
/// `SwiftDataMealStore` has to reproduce.
public actor InMemoryMealStore: MealStore {
    private struct ChildData {
        var tickets: [Date: MealTicket] = [:]
        var details: [Date: [MealDetail]] = [:]
        var balances: [Int] = []
        var lastRefreshedAt: Date?
        var displayName: String?
        var schoolName: String?
        var photoData: Data?
    }

    private var children: [UUID: ChildData] = [:]
    private var profiles: [UUID: (displayName: String?, schoolName: String?, photoData: Data?)] = [:]
    /// Lets a test double mirror `markRefreshed` onto its `ChildDirectory`: in
    /// the app both write the same `StoredChild` row, so the doubles need the
    /// same wiring to behave identically.
    private var onRefreshed: (@Sendable (UUID, Date) async -> Void)?

    /// Same reason as `onRefreshed`: in the app the profile lives on the shared
    /// `StoredChild` row, so the doubles have to mirror it for the header to
    /// show the fetched name and photo.
    private var onProfileUpdated: (@Sendable (UUID, String?, String?, Data?) async -> Void)?

    public init(
        onRefreshed: (@Sendable (UUID, Date) async -> Void)? = nil,
        onProfileUpdated: (@Sendable (UUID, String?, String?, Data?) async -> Void)? = nil
    ) {
        self.onRefreshed = onRefreshed
        self.onProfileUpdated = onProfileUpdated
    }

    public func updateChildProfile(
        displayName: String?,
        schoolName: String?,
        photoData: Data?,
        for childID: UUID
    ) async throws {
        if let displayName { children[childID, default: ChildData()].displayName = displayName }
        if let schoolName { children[childID, default: ChildData()].schoolName = schoolName }
        if let photoData { children[childID, default: ChildData()].photoData = photoData }
        profiles[childID] = (displayName, schoolName, photoData)
        await onProfileUpdated?(childID, displayName, schoolName, photoData)
    }

    /// Test helper: the last profile written for a child.
    public func profile(for childID: UUID) -> (displayName: String?, schoolName: String?, photoData: Data?)? {
        profiles[childID]
    }

    public func upsertTickets(_ tickets: [MealTicket], for childID: UUID) async throws {
        for ticket in tickets {
            children[childID, default: ChildData()].tickets[ticket.date] = ticket
        }
    }

    public func upsertDetails(_ details: [MealDetail], for childID: UUID) async throws {
        for detail in details {
            children[childID, default: ChildData()]
                .details[detail.date, default: []]
                .removeAll { $0.period == detail.period }
            children[childID]?.details[detail.date, default: []].append(detail)
        }
    }

    public func appendBalance(_ cents: Int, for childID: UUID) async throws {
        children[childID, default: ChildData()].balances.append(cents)
    }

    public func markRefreshed(_ date: Date, for childID: UUID) async throws {
        children[childID, default: ChildData()].lastRefreshedAt = date
        await onRefreshed?(childID, date)
    }

    public func tickets(for childID: UUID, in month: MonthWindow) async throws -> [MealTicket] {
        let all = children[childID]?.tickets.values ?? [:].values
        return all
            .filter { $0.date >= month.startDate && $0.date <= month.endDate }
            .sorted { $0.date < $1.date }
    }

    public func details(for childID: UUID, on date: Date) async throws -> [MealDetail] {
        let day = GiaeClient.defaultCalendar.startOfDay(for: date)
        return (children[childID]?.details[day] ?? []).sorted { $0.period < $1.period }
    }

    public func latestBalance(for childID: UUID) async throws -> Int? {
        children[childID]?.balances.last
    }

    public func lastRefreshed(for childID: UUID) -> Date? {
        children[childID]?.lastRefreshedAt
    }

    /// Test helper: how many balance rows exist, i.e. whether a refresh appended
    /// a new one instead of overwriting.
    public func balanceHistory(for childID: UUID) -> [Int] {
        children[childID]?.balances ?? []
    }
}
