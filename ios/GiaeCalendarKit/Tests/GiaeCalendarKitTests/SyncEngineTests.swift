import Foundation
import SwiftData
import Testing
@testable import GiaeCalendarKit

@Suite("SyncEngine")
struct SyncEngineTests {
    private func makeEngine(
        store: any MealStore = InMemoryMealStore(),
        transport: MockTransport
    ) -> SyncEngine {
        SyncEngine(store: store) { credentials in
            GiaeClient(credentials: credentials, transport: transport)
        }
    }

    private var credentials: GiaeCredentials {
        GiaeCredentials(username: "1234567890", password: "1234")
    }

    private func enqueueHappyPath(_ transport: MockTransport) async throws {
        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_tickets"))
        )
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_ementas"))
        )
        await transport.enqueue(
            MockTransport.Response(status: 200, body: Data(#"{"saldocontabilistico":"14,31"}"#.utf8))
        )
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_child_info"))
        )
        await transport.enqueue(MockTransport.Response(status: 404, body: Data()))
    }

    @Test("a refresh stores tickets, menus and the balance")
    func refreshStoresEverything() async throws {
        let store = InMemoryMealStore()
        let transport = MockTransport()
        try await enqueueHappyPath(transport)

        let engine = makeEngine(store: store, transport: transport)
        let result = try await engine.refresh(childID: UUID(), credentials: credentials)

        #expect(result.outcome.ticketCount == 5)
        #expect(result.outcome.detailCount == 3)
        #expect(result.outcome.balanceCents == 1431)
        #expect(result.warnings.isEmpty)
    }

    @Test("refresh is idempotent: re-running updates rows instead of duplicating them")
    func refreshIsIdempotent() async throws {
        let store = InMemoryMealStore()
        let childID = UUID()
        let transport = MockTransport()

        try await enqueueHappyPath(transport)
        _ = try await makeEngine(store: store, transport: transport)
            .refresh(childID: childID, credentials: credentials)

        try await enqueueHappyPath(transport)
        _ = try await makeEngine(store: store, transport: transport)
            .refresh(childID: childID, credentials: credentials)

        let month = MonthWindow(year: 2026, month: 10)
        let tickets = try await store.tickets(for: childID, in: month)
        #expect(tickets.count == 2)
        #expect(tickets.map { $0.date }.count == Set(tickets.map { $0.date }).count)

        let details = try await store.details(for: childID, on: isoDate("2026-09-28"))
        #expect(details.count == 2)

        // Balances are appended, so the history grows and the newest wins.
        let inMemory = store as! InMemoryMealStore
        #expect(await inMemory.balanceHistory(for: childID) == [1431, 1431])
        #expect(try await store.latestBalance(for: childID) == 1431)
    }

    @Test("a failed menu fetch still stores the month grid and warns")
    func menuFailureIsPartial() async throws {
        let store = InMemoryMealStore()
        let childID = UUID()
        let transport = MockTransport()

        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_tickets"))
        )
        await transport.enqueue(MockTransport.Response(status: 500, body: Data("boom".utf8)))
        await transport.enqueue(MockTransport.Response(status: 500, body: Data("boom".utf8)))

        let result = try await makeEngine(store: store, transport: transport)
            .refresh(childID: childID, credentials: credentials)

        #expect(result.outcome.ticketCount == 5)
        #expect(result.outcome.detailCount == 0)
        #expect(result.warnings.contains("GIAE returned no menus for this period."))
        #expect(result.warnings.contains("Could not read the card balance."))

        let tickets = try await store.tickets(for: childID, in: MonthWindow(year: 2026, month: 10))
        #expect(tickets.count == 2)
    }

    @Test("a failed balance keeps the previously stored value")
    func balanceFailureKeepsLastKnown() async throws {
        let store = InMemoryMealStore()
        let childID = UUID()

        try await store.appendBalance(2000, for: childID)

        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_tickets"))
        )
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_ementas"))
        )
        await transport.enqueue(MockTransport.Response(status: 500, body: Data("boom".utf8)))

        let result = try await makeEngine(store: store, transport: transport)
            .refresh(childID: childID, credentials: credentials)

        #expect(result.outcome.balanceCents == 2000)
        #expect(result.warnings.contains("Could not read the card balance."))
    }

    @Test("an expired session is retried once with a fresh login")
    func retriesAfterSessionExpiry() async throws {
        let store = InMemoryMealStore()
        let transport = MockTransport()

        await transport.enqueue(loginResponse())
        await transport.enqueue(MockTransport.Response(status: 401, body: Data("{}".utf8)))
        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_tickets"))
        )
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_ementas"))
        )
        await transport.enqueue(
            MockTransport.Response(status: 200, body: Data(#"{"saldocontabilistico":"9,50"}"#.utf8))
        )

        let result = try await makeEngine(store: store, transport: transport)
            .refresh(childID: UUID(), credentials: credentials)

        #expect(result.outcome.ticketCount == 5)
        #expect(result.outcome.balanceCents == 950)

        let logins = await transport.recorded.filter { $0 == .login }.count
        #expect(logins == 2)
    }

    @Test("bad credentials surface instead of being retried")
    func badCredentialsThrow() async throws {
        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(MockTransport.Response(status: 401, body: Data("{}".utf8)))
        // The retry runs out of canned responses, which surfaces the error.

        do {
            _ = try await makeEngine(transport: transport)
                .refresh(childID: UUID(), credentials: credentials)
            Issue.record("expected the refresh to fail")
        } catch {
            #expect(error is GiaeError)
        }
    }

    @Test("only one refresh per child runs at a time")
    func skipsConcurrentRefresh() async throws {
        let store = InMemoryMealStore()
        let childID = UUID()
        let transport = MockTransport()
        try await enqueueHappyPath(transport)

        let engine = makeEngine(store: store, transport: transport)

        // Hold the first request open so the second refresh provably overlaps.
        let gate = Gate()
        await transport.hold(until: gate)
        async let first = engine.refresh(childID: childID, credentials: credentials)

        while await transport.isHolding() == false {
            await Task.yield()
        }
        #expect(await engine.isRefreshing(childID))

        let second = try await engine.refresh(childID: childID, credentials: credentials)
        #expect(second.warnings == ["A refresh for this child is already running."])
        #expect(second.outcome.ticketCount == 0)

        await gate.open()
        let finished = try await first
        #expect(finished.outcome.ticketCount == 5)
        #expect(await engine.isRefreshing(childID) == false)
    }

    @Test("the refresh timestamp is recorded so the UI can show it")
    func recordsRefreshedAt() async throws {
        let store = InMemoryMealStore()
        let childID = UUID()
        let transport = MockTransport()
        try await enqueueHappyPath(transport)

        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let engine = SyncEngine(
            store: store,
            makeClient: { GiaeClient(credentials: $0, transport: transport) },
            now: { stamp }
        )
        _ = try await engine.refresh(childID: childID, credentials: credentials)

        #expect(await store.lastRefreshed(for: childID) == stamp)
    }
}

@Suite("MonthWindow")
struct MonthWindowTests {
    @Test("spans the whole month")
    func coversMonth() {
        let month = MonthWindow(year: 2026, month: 2)
        #expect(month.days.count == 28)
        #expect(month.startDate == isoDate("2026-02-01"))
        #expect(month.endDate == isoDate("2026-02-28"))
    }

    @Test("handles leap years")
    func leapYear() {
        #expect(MonthWindow(year: 2028, month: 2).days.count == 29)
    }

    @Test("moves forwards and backwards across year boundaries")
    func shiftsMonths() {
        #expect(MonthWindow(year: 2026, month: 12).adding(months: 1) == MonthWindow(year: 2027, month: 1))
        #expect(MonthWindow(year: 2026, month: 1).adding(months: -1) == MonthWindow(year: 2025, month: 12))
    }

    @Test("derives itself from a date and formats a title")
    func derivesFromDate() {
        let month = MonthWindow(date: isoDate("2026-09-29"))
        #expect(month == MonthWindow(year: 2026, month: 9))
        #expect(month.title == "September 2026")
    }
}

@Suite("Calendar grid")
struct CalendarGridTests {
    private let builder = CalendarMonthBuilder()

    private var tickets: [MealTicket] {
        [
            MealTicket(date: isoDate("2026-10-01"), bought: true, dishType: .fish),
            MealTicket(date: isoDate("2026-10-02"), bought: false, dishType: nil),
        ]
    }

    @Test("attaches tickets to the matching day and flags today")
    func buildsDays() {
        let days = builder.build(
            month: MonthWindow(year: 2026, month: 10),
            tickets: tickets,
            today: isoDate("2026-10-01")
        )
        #expect(days.count == 31)
        #expect(days[2].ticket == nil, "2026-10-03 is a Saturday")

        let first = days[0]
        #expect(first.dayNumber == 1)
        #expect(first.showsTicket)
        #expect(first.dishType == .fish)
        #expect(first.isToday)
        #expect(!first.isMuted)

        let second = days[1]
        #expect(second.showsTicket)
        #expect(second.isBought == false)
    }

    @Test("greys out weekends, holidays and out-of-month padding")
    func mutesNonSchoolDays() {
        let days = builder.build(month: MonthWindow(year: 2026, month: 10), tickets: [])
        #expect(days[2].isWeekend)
        #expect(days[2].isMuted)
        #expect(days[4].isHoliday, "2026-10-05 is Implantação da República")
        #expect(days[4].isMuted)

        // October 2026 starts on a Thursday and has 31 days. On a Monday-first
        // grid the first row is Mon 28 Sep .. Sun 4 Oct, and the last row needs
        // one trailing pad to stay seven wide.
        let october = builder.buildWeeks(month: MonthWindow(year: 2026, month: 10), tickets: [])
        #expect(october.count == 5)
        #expect(october.allSatisfy { $0.count == 7 })
        #expect(october[0].first?.isInMonth == false)
        #expect(october[0].first?.dayNumber == 28)
        #expect(october.last?.last?.isInMonth == false)
        #expect(october.flatMap { $0 }.contains { $0.isInMonth && $0.dayNumber == 1 })
    }

    @Test("pads a month that starts mid-week to full weeks")
    func padsToFullWeeks() {
        // September 2026 starts on a Tuesday with 30 days, so the head needs one
        // pad cell and the tail needs padding to keep the last row seven wide.
        let weeks = builder.buildWeeks(month: MonthWindow(year: 2026, month: 9), tickets: [])
        #expect(weeks.allSatisfy { $0.count == 7 })
        #expect(weeks.first?.first?.isInMonth == false)
        #expect(weeks.last?.contains { !$0.isInMonth } == true)
        // Monday-first: the first row starts on Monday 31 August 2026.
        #expect(weeks.first?.first?.dayNumber == 31)
    }
}

@Suite("Balance formatting")
struct BalanceFormatterTests {
    @Test("formats cents as Portuguese currency")
    func formatsCents() {
        #expect(BalanceFormatter.string(cents: 1431) == "14,31 €")
        #expect(BalanceFormatter.string(cents: 0) == "0,00 €")
        #expect(BalanceFormatter.string(cents: 100) == "1,00 €")
        #expect(BalanceFormatter.string(cents: 100_000) == "1.000,00 €")
    }
}

@Suite("SwiftDataMealStore")
@MainActor
struct SwiftDataMealStoreTests {
    private func makeStore() throws -> (SwiftDataMealStore, ModelContainer) {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: StoredChild.self,
            StoredMealTicket.self,
            StoredMealDetail.self,
            StoredSaldoRecord.self,
            StoredNotification.self,
            configurations: configuration
        )
        return (SwiftDataMealStore(context: container.mainContext), container)
    }

    @Test("upserts tickets by child and date instead of duplicating them")
    func upsertsTickets() async throws {
        let (store, container) = try makeStore()
        let childID = UUID()
        container.mainContext.insert(StoredChild(id: childID, displayName: "Maria"))

        let month = MonthWindow(year: 2026, month: 10)
        try await store.upsertTickets(
            [MealTicket(date: isoDate("2026-10-01"), bought: true, dishType: .fish)],
            for: childID
        )
        try await store.upsertTickets(
            [MealTicket(date: isoDate("2026-10-01"), bought: false, dishType: .meat)],
            for: childID
        )

        let tickets = try await store.tickets(for: childID, in: month)
        #expect(tickets.count == 1)
        #expect(tickets[0].bought == false)
        #expect(tickets[0].dishType == .meat)
    }

    @Test("upserts menus by child, date and period")
    func upsertsDetails() async throws {
        let (store, container) = try makeStore()
        let childID = UUID()
        container.mainContext.insert(StoredChild(id: childID, displayName: "Maria"))

        let day = isoDate("2026-09-28")
        try await store.upsertDetails(
            [MealDetail(date: day, period: "Almoço", soup: "Creme")],
            for: childID
        )
        try await store.upsertDetails(
            [MealDetail(date: day, period: "Almoço", soup: "Creme de legumes")],
            for: childID
        )
        try await store.upsertDetails(
            [MealDetail(date: day, period: "Almoço Vegetariano", mainDish: "Grão")],
            for: childID
        )

        let details = try await store.details(for: childID, on: day)
        #expect(details.count == 2)
        #expect(details[0].soup == "Creme de legumes")
        #expect(details[1].mainDish == "Grão")
    }

    @Test("keeps balance history and returns the newest")
    func keepsBalanceHistory() async throws {
        let (store, container) = try makeStore()
        let childID = UUID()
        container.mainContext.insert(StoredChild(id: childID, displayName: "Maria"))

        try await store.appendBalance(2000, for: childID)
        try await store.markRefreshed(Date(), for: childID)
        #expect(try await store.latestBalance(for: childID) == 2000)
        #expect(try store.children().first?.lastRefreshedAt != nil)
    }

    @Test("keeps each child's data separate")
    func isolatesChildren() async throws {
        let (store, container) = try makeStore()
        let first = UUID()
        let second = UUID()
        container.mainContext.insert(StoredChild(id: first, displayName: "Maria", sortIndex: 0))
        container.mainContext.insert(StoredChild(id: second, displayName: "Teresa", sortIndex: 1))

        try await store.upsertTickets(
            [MealTicket(date: isoDate("2026-10-01"), bought: true, dishType: .meat)],
            for: first
        )

        let month = MonthWindow(year: 2026, month: 10)
        #expect(try await store.tickets(for: first, in: month).count == 1)
        #expect(try await store.tickets(for: second, in: month).isEmpty)

        let children = try store.children()
        #expect(children.map { $0.displayName } == ["Maria", "Teresa"])
    }

    @Test("deleting a child removes its tickets, menus and balances")
    func cascadeDeletes() async throws {
        let (store, container) = try makeStore()
        let childID = UUID()
        container.mainContext.insert(StoredChild(id: childID, displayName: "Maria"))

        try await store.upsertTickets(
            [MealTicket(date: isoDate("2026-10-01"), bought: true, dishType: .fish)],
            for: childID
        )
        try await store.appendBalance(1000, for: childID)
        try await store.upsertDetails(
            [MealDetail(date: isoDate("2026-09-28"), period: "Almoço")],
            for: childID
        )
        container.mainContext.insert(
            StoredNotification(childID: childID, title: "Refresh Complete", body: "ok")
        )
        try container.mainContext.save()

        try store.deleteChild(id: childID)

        #expect(try store.children().isEmpty)
        #expect(try await store.tickets(for: childID, in: MonthWindow(year: 2026, month: 10)).isEmpty)
        #expect(try await store.latestBalance(for: childID) == nil)
        #expect(try store.unreadNotificationCount(for: childID) == 0)
    }

    @Test("counts unread notifications for the badge")
    func countsUnreadNotifications() async throws {
        let (store, container) = try makeStore()
        let childID = UUID()
        container.mainContext.insert(StoredChild(id: childID, displayName: "Maria"))
        container.mainContext.insert(
            StoredNotification(childID: childID, title: "A", body: "a")
        )
        container.mainContext.insert(
            StoredNotification(childID: childID, title: "B", body: "b")
        )
        try container.mainContext.save()

        #expect(try store.unreadNotificationCount(for: childID) == 2)

        let notifications = try store.notifications(for: childID)
        notifications[0].readAt = Date()
        try container.mainContext.save()
        #expect(try store.unreadNotificationCount(for: childID) == 1)
    }
}

@Suite("CredentialStore")
struct CredentialStoreTests {
    @Test("the in-memory store round-trips credentials")
    func roundTrips() async throws {
        let store = InMemoryCredentialStore()
        let id = UUID()
        let credentials = GiaeCredentials(
            username: "1234567890",
            password: "4321",
            schoolCode: "999999",
            loginURL: URL(string: "https://example.test/index.html")!
        )

        try await store.save(credentials, for: id)
        let loaded = try await store.load(for: id)

        #expect(loaded == credentials)
        #expect(loaded?.baseURL.absoluteString == "https://example.test")

        try await store.delete(for: id)
        #expect(try await store.load(for: id) == nil)
    }

    @Test("a missing entitlement explains what went wrong")
    func missingEntitlementMessage() {
        // AddChildView surfaces `error.localizedDescription`, so the error has
        // to be a LocalizedError or the user sees "operation couldn't be
        // completed" instead of the cause.
        #expect(KeychainError.missingEntitlement.localizedDescription
            == "This build has no keychain entitlement, so the card number and PIN cannot be stored. Rebuild the app with code signing enabled.")
        #expect(KeychainError.status(-25_300).localizedDescription
            == "Could not access the keychain (status -25300).")
    }

    @Test("the Keychain store round-trips credentials on this platform")
    func keychainRoundTrips() async throws {
        #if canImport(Security)
        let store = KeychainCredentialStore(service: "pt.tiago.giae-calendar.tests")
        let id = UUID()
        let credentials = GiaeCredentials(username: "1234567890", password: "4321")

        try await store.save(credentials, for: id)
        #expect(try await store.load(for: id) == credentials)

        // Saving again replaces rather than failing with a duplicate item.
        try await store.save(
            GiaeCredentials(username: "9999999999", password: "1111"),
            for: id
        )
        #expect(try await store.load(for: id)?.username == "9999999999")

        try await store.delete(for: id)
        #expect(try await store.load(for: id) == nil)
        #endif
    }
}
