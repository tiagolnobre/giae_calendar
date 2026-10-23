import Foundation
import Testing
@testable import GiaeCalendarKit

@Suite("CalendarViewModel")
@MainActor
struct CalendarViewModelTests {
    /// Seeds stored data before the view model reads it, standing in for data a
    /// previous refresh left in the database.
    private typealias Seed = @Sendable (any MealStore) async throws -> Void

    private func makeViewModel(
        directory: InMemoryChildDirectory = InMemoryChildDirectory(),
        credentials: InMemoryCredentialStore = InMemoryCredentialStore(),
        transport: MockTransport = MockTransport(),
        now: Date = isoDate("2026-09-29"),
        seed: Seed? = nil
    ) async -> CalendarViewModel {
        // In the app the meal store and the child directory share one SwiftData
        // context, so both see `lastRefreshedAt`; the doubles are wired to match.
        let store = InMemoryMealStore { childID, date in
            try? await directory.setLastRefreshed(date, for: childID)
        }
        try? await seed?(store)
        return CalendarViewModel(
            store: store,
            directory: directory,
            credentials: credentials,
            syncEngineFactory: SyncEngineFactory { store in
                SyncEngine(store: store, makeClient: { GiaeClient(credentials: $0, transport: transport) })
            },
            now: { now }
        )
    }

    private func seedChild(
        in directory: InMemoryChildDirectory,
        name: String = "Maria Nobre",
        cardNumber: String = "1234567890"
    ) async throws -> (ChildSummary, UUID) {
        let credentialID = UUID()
        let child = try await directory.addChild(
            displayName: name,
            credentialID: credentialID,
            schoolName: "Escola GIAE",
            schoolCode: GiaeCredentials.defaultSchoolCode,
            sortIndex: 0
        )
        return (child, credentialID)
    }

    @Test("loads the current month and selects the first child")
    func loadsCurrentMonth() async throws {
        let directory = InMemoryChildDirectory()
        let (_, credentialID) = try await seedChild(in: directory)

        let child = try #require(try await directory.allChildren().first)
        let viewModel = await makeViewModel(directory: directory) { store in
            try await store.upsertTickets(
                [MealTicket(date: isoDate("2026-09-29"), bought: true, dishType: .meat)],
                for: child.id
            )
        }
        await viewModel.load()

        #expect(viewModel.state == .loaded)
        #expect(viewModel.month == MonthWindow(year: 2026, month: 9))
        #expect(viewModel.selectedChildID == child.id)
        #expect(viewModel.selectedChild?.displayName == "Maria Nobre")
        #expect(viewModel.weeks.allSatisfy { $0.count == 7 })

        let withTicket = viewModel.weeks.flatMap { $0 }.first { $0.showsTicket }
        #expect(withTicket?.isToday == true)
        #expect(withTicket?.dayNumber == 29)
        _ = credentialID
    }

    @Test("no children means an empty grid rather than an error")
    func emptyWithoutChildren() async throws {
        let viewModel = await makeViewModel()
        await viewModel.load()

        #expect(viewModel.state == .loaded)
        #expect(viewModel.children.isEmpty)
        #expect(viewModel.selectedChildID == nil)
        #expect(viewModel.weeks.isEmpty)
        #expect(viewModel.balanceText == nil)
    }

    @Test("switching children swaps the grid, balance and badge")
    func switchesChildren() async throws {
        let directory = InMemoryChildDirectory()
        let (first, _) = try await seedChild(in: directory)
        let secondCredential = UUID()
        let second = try await directory.addChild(
            displayName: "Teresa Nobre",
            credentialID: secondCredential,
            schoolName: "Escola GIAE",
            schoolCode: GiaeCredentials.defaultSchoolCode,
            sortIndex: 1
        )
        await directory.setUnreadCount(2, for: second.id)

        let store = InMemoryMealStore()
        try await store.upsertTickets(
            [MealTicket(date: isoDate("2026-09-29"), bought: true, dishType: .fish)],
            for: second.id
        )
        try await store.appendBalance(1431, for: second.id)

        let viewModel = await makeViewModel(directory: directory) { store in
            try await store.upsertTickets(
                [MealTicket(date: isoDate("2026-09-29"), bought: true, dishType: .fish)],
                for: second.id
            )
            try await store.appendBalance(1431, for: second.id)
        }
        await viewModel.load()
        #expect(viewModel.selectedChildID == first.id)
        #expect(viewModel.balanceText == nil)

        await viewModel.selectChild(second.id)
        #expect(viewModel.selectedChildID == second.id)
        #expect(viewModel.selectedChild?.displayName == "Teresa Nobre")
        #expect(viewModel.unreadCount == 2)
        #expect(viewModel.balanceText == "14,31 €")
        #expect(viewModel.weeks.flatMap { $0 }.contains { $0.dishType == .fish })

        await viewModel.markNotificationsRead()
        #expect(viewModel.unreadCount == 0)
    }

    @Test("month navigation reloads the right month and today resets it")
    func navigatesMonths() async throws {
        let directory = InMemoryChildDirectory()
        let (child, _) = try await seedChild(in: directory)
        let viewModel = await makeViewModel(directory: directory) { store in
            try await store.upsertTickets(
                [MealTicket(date: isoDate("2026-10-01"), bought: true, dishType: .meat)],
                for: child.id
            )
        }
        await viewModel.load()

        #expect(viewModel.weeks.flatMap { $0 }.allSatisfy { !$0.showsTicket })

        await viewModel.moveMonth(by: 1)
        #expect(viewModel.month == MonthWindow(year: 2026, month: 10))
        #expect(viewModel.weeks.flatMap { $0 }.contains { $0.showsTicket })

        await viewModel.moveMonth(by: -2)
        #expect(viewModel.month == MonthWindow(year: 2026, month: 8))

        await viewModel.goToToday()
        #expect(viewModel.month == MonthWindow(year: 2026, month: 9))
    }

    @Test("selecting a day loads that day's menus and clears on close")
    func selectsDay() async throws {
        let directory = InMemoryChildDirectory()
        let (child, _) = try await seedChild(in: directory)
        let store = InMemoryMealStore()
        try await store.upsertDetails(
            [
                MealDetail(date: isoDate("2026-09-29"), period: "Almoço", soup: "Sopa de peixe"),
                MealDetail(date: isoDate("2026-09-29"), period: "Almoço Vegetariano", mainDish: "Grão"),
            ],
            for: child.id
        )

        let viewModel = await makeViewModel(directory: directory) { store in
            try await store.upsertDetails(
                [
                    MealDetail(date: isoDate("2026-09-29"), period: "Almoço", soup: "Sopa de peixe"),
                    MealDetail(date: isoDate("2026-09-29"), period: "Almoço Vegetariano", mainDish: "Grão"),
                ],
                for: child.id
            )
        }
        await viewModel.load()

        let day = try #require(
            viewModel.weeks.flatMap { $0 }.first { $0.dayNumber == 29 && $0.isInMonth }
        )
        await viewModel.selectDay(day)
        #expect(viewModel.selectedDay?.dayNumber == 29)
        #expect(viewModel.selectedDayDetails.count == 2)
        #expect(viewModel.selectedDayDetails.map { $0.period } == ["Almoço", "Almoço Vegetariano"])

        viewModel.clearSelection()
        #expect(viewModel.selectedDay == nil)
        #expect(viewModel.selectedDayDetails.isEmpty)
    }

    @Test("padding days are not selectable")
    func ignoresPaddingDays() async throws {
        let directory = InMemoryChildDirectory()
        try await seedChild(in: directory)
        let viewModel = await makeViewModel(directory: directory)
        await viewModel.load()

        let padding = try #require(viewModel.weeks.flatMap { $0 }.first { !$0.isInMonth })
        await viewModel.selectDay(padding)
        #expect(viewModel.selectedDay == nil)
    }

    @Test("refreshing pulls GIAE data into the grid and records the timestamp")
    func refreshesFromGiae() async throws {
        let directory = InMemoryChildDirectory()
        let (child, credentialID) = try await seedChild(in: directory)
        let credentials = InMemoryCredentialStore()
        try await credentials.save(
            GiaeCredentials(username: "1234567890", password: "1234"),
            for: credentialID
        )

        let transport = MockTransport()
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

        let viewModel = await makeViewModel(
            directory: directory,
            credentials: credentials,
            transport: transport
        )
        await viewModel.load()
        #expect(viewModel.balanceText == nil)

        #expect(await viewModel.refresh())

        #expect(viewModel.warnings.isEmpty)
        #expect(viewModel.balanceText == "14,31 €")
        #expect(viewModel.lastRefreshedAt != nil)
        #expect(viewModel.lastRefreshText?.hasPrefix("Updated") == true)
        // The grid keeps the October tickets even though September is displayed.
        #expect(viewModel.month == MonthWindow(year: 2026, month: 9))

        await viewModel.moveMonth(by: 1)
        #expect(viewModel.weeks.flatMap { $0 }.contains { $0.showsTicket })
        #expect(viewModel.selectedChildID == child.id)
    }

    @Test("a missing menu or balance surfaces as a warning, not a failure")
    func partialRefreshWarns() async throws {
        let directory = InMemoryChildDirectory()
        let (_, credentialID) = try await seedChild(in: directory)
        let credentials = InMemoryCredentialStore()
        try await credentials.save(
            GiaeCredentials(username: "1234567890", password: "1234"),
            for: credentialID
        )

        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_tickets"))
        )
        await transport.enqueue(MockTransport.Response(status: 500, body: Data("boom".utf8)))
        await transport.enqueue(MockTransport.Response(status: 500, body: Data("boom".utf8)))
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_child_info"))
        )
        await transport.enqueue(MockTransport.Response(status: 404, body: Data()))

        let viewModel = await makeViewModel(
            directory: directory,
            credentials: credentials,
            transport: transport
        )
        await viewModel.load()

        #expect(await viewModel.refresh())
        #expect(viewModel.warnings.count == 2)
        #expect(viewModel.state == .loaded)
    }

    @Test("a GIAE login failure is reported to the user")
    func loginFailureIsReported() async throws {
        let directory = InMemoryChildDirectory()
        let (_, credentialID) = try await seedChild(in: directory)
        let credentials = InMemoryCredentialStore()
        try await credentials.save(
            GiaeCredentials(username: "1234567890", password: "wrong"),
            for: credentialID
        )

        let transport = MockTransport()
        await transport.enqueue(MockTransport.Response(status: 401, body: Data("nope".utf8)))

        let viewModel = await makeViewModel(
            directory: directory,
            credentials: credentials,
            transport: transport
        )
        await viewModel.load()

        #expect(await viewModel.refresh() == false)
        #expect(viewModel.state == .failed("GIAE rejected the card number or PIN for this child."))
    }

    @Test("refreshing without saved credentials explains what is missing")
    func missingCredentials() async throws {
        let directory = InMemoryChildDirectory()
        try await seedChild(in: directory)

        let viewModel = await makeViewModel(directory: directory)
        await viewModel.load()

        #expect(await viewModel.refresh() == false)
        #expect(viewModel.state == .failed("No GIAE credentials saved for Maria Nobre."))
    }

    @Test("adding a child stores the PIN in the keychain and selects the new child")
    func addsChild() async throws {
        let directory = InMemoryChildDirectory()
        let credentials = InMemoryCredentialStore()
        let viewModel = await makeViewModel(directory: directory, credentials: credentials)
        await viewModel.load()
        #expect(viewModel.children.isEmpty)

        let giae = GiaeCredentials(username: "9999999999", password: "4321")
        try await viewModel.addChild(displayName: "Teresa Nobre", credentials: giae)

        #expect(viewModel.children.count == 1)
        let child = try #require(viewModel.selectedChild)
        #expect(child.displayName == "Teresa Nobre")
        #expect(try await credentials.load(for: child.credentialID) == giae)
    }

    @Test("adding a child without a name falls back to the card number")
    func addsChildWithFallbackName() async throws {
        let directory = InMemoryChildDirectory()
        let viewModel = await makeViewModel(directory: directory)
        await viewModel.load()

        try await viewModel.addChild(
            displayName: "",
            credentials: GiaeCredentials(username: "9999999999", password: "4321")
        )
        #expect(viewModel.children.first?.displayName == "9999999999")
    }

    @Test("removing a child also removes its credentials")
    func removesChild() async throws {
        let directory = InMemoryChildDirectory()
        let (child, credentialID) = try await seedChild(in: directory)
        let credentials = InMemoryCredentialStore()
        try await credentials.save(
            GiaeCredentials(username: "1234567890", password: "1234"),
            for: credentialID
        )

        let viewModel = await makeViewModel(directory: directory, credentials: credentials)
        await viewModel.load()

        try await viewModel.removeChild(child.id)
        #expect(viewModel.children.isEmpty)
        #expect(try await credentials.load(for: credentialID) == nil)
    }
}
