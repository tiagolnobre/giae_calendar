import Foundation
import Testing
@testable import GiaeCalendarKit

/// A one-shot latch, so tests can hold a response open and inspect the state of
/// the code under test while it waits.
actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}

/// Replays canned GIAE payloads so the client can be tested end to end without
/// a network or a live account.
actor MockTransport: GiaeTransport {
    enum Recorded: Equatable, Sendable {
        case login
        case refeicoes(action: String)
        case avaliacoes
        case photo
    }

    private var responders: [(URLRequest) throws -> (Data, HTTPURLResponse)] = []
    private(set) var requests: [URLRequest] = []
    private(set) var recorded: [Recorded] = []
    private var gate: Gate?
    private var blocked = false

    /// Blocks the next response until `gate` opens, so a test can observe the
    /// client while a request is in flight.
    func hold(until gate: Gate) {
        self.gate = gate
    }

    func isHolding() -> Bool { blocked }

    struct Response {
        let status: Int
        let body: Data
        var setCookie: [String] = []

        func make() -> (Data, HTTPURLResponse) {
            var headers: [String: String] = [:]
            if !setCookie.isEmpty {
                headers["Set-Cookie"] = setCookie.joined(separator: ", ")
            }
            let response = HTTPURLResponse(
                url: URL(string: "https://aemgn.giae.pt/cgi-bin/webgiae2.exe/refeicoes")!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            )!
            return (body, response)
        }
    }

    func enqueue(_ response: Response) {
        responders.append { _ in response.make() }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        if request.url?.path.contains("fotos_utentes") == true {
            recorded.append(.photo)
        } else if request.url?.path.hasSuffix("loginv2") == true {
            recorded.append(.login)
        } else if body.contains("get_dados_iniciais") {
            recorded.append(.avaliacoes)
        } else if body.contains("get_refeicoes_compra") {
            recorded.append(.refeicoes(action: "get_refeicoes_compra"))
        } else if body.contains("get_ementas") {
            recorded.append(.refeicoes(action: "get_ementas"))
        }

        guard !responders.isEmpty else {
            throw GiaeError.transport("no canned response left for \(request.url?.path ?? "?")")
        }
        let response = responders.removeFirst()

        if let gate {
            blocked = true
            await gate.wait()
            blocked = false
            self.gate = nil
        }

        return try response(request)
    }

    func bodies() -> [String] {
        requests.compactMap { String(data: $0.httpBody ?? Data(), encoding: .utf8) }
    }

    func cookies() -> [String?] {
        requests.compactMap { $0.value(forHTTPHeaderField: "Cookie") }
    }
}

internal func fixture(_ name: String) throws -> Data {
    let bundle = Bundle.module
    let url = try #require(
        bundle.url(forResource: "Fixtures/\(name)", withExtension: "json")
            ?? bundle.url(forResource: name, withExtension: "json")
    )
    return try Data(contentsOf: url)
}

internal func makeClient(
    transport: MockTransport,
    username: String = "1234567890",
    password: String = "1234"
) -> GiaeClient {
    GiaeClient(
        credentials: GiaeCredentials(
            username: username,
            password: password,
            schoolCode: "161676",
            loginURL: URL(string: "https://aemgn.giae.pt/index.html")!
        ),
        transport: transport
    )
}

internal let sessionCookie = "JSESSIONID=abc123; path=/; HttpOnly"

internal func loginResponse() -> MockTransport.Response {
    MockTransport.Response(status: 200, body: Data("{}".utf8), setCookie: [sessionCookie])
}

/// Captures the error a throwing call produces, for exact-equality checks.
func captureError(_ operation: () async throws -> some Any) async -> GiaeError? {
    do {
        _ = try await operation()
        return nil
    } catch let error as GiaeError {
        return error
    } catch {
        return nil
    }
}

@Suite("GiaeClient login")
struct GiaeClientLoginTests {
    @Test("posts the GIAE login payload and keeps the session cookie")
    func postsLoginPayload() async throws {
        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_tickets"))
        )

        let client = makeClient(transport: transport)
        _ = try await client.fetchMealTickets()

        let bodies = await transport.bodies()
        let login = try #require(bodies.first)
        let payload = try #require(
            try JSONSerialization.jsonObject(with: Data(login.utf8)) as? [String: String]
        )

        #expect(payload["modo"] == "manual")
        #expect(payload["escola"] == "161676")
        #expect(payload["nrcartao"] == "1234567890")
        #expect(payload["codigo"] == "1234")
        #expect(payload["urlrecuperacao"] == "https://aemgn.giae.pt/index.html")
    }

    @Test("sends GIAE's ajax headers and points the endpoint at the base URL")
    func sendsAjaxHeaders() async throws {
        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_tickets"))
        )

        let client = makeClient(transport: transport)
        _ = try await client.fetchMealTickets()

        let requests = await transport.requests
        let first = try #require(requests.first)
        #expect(first.url?.absoluteString == "https://aemgn.giae.pt/cgi-bin/webgiae2.exe/loginv2")
        #expect(first.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(first.value(forHTTPHeaderField: "X-Requested-With") == "XMLHttpRequest")
        #expect(first.value(forHTTPHeaderField: "Referer") == "https://aemgn.giae.pt/index.html")
        #expect(first.value(forHTTPHeaderField: "Origin") == "https://aemgn.giae.pt")
        #expect(first.value(forHTTPHeaderField: "Cookie") == nil)
    }

    @Test("reuses the cookie instead of logging in again")
    func reusesSessionCookie() async throws {
        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_tickets"))
        )

        let client = makeClient(transport: transport)
        _ = try await client.fetchMealTickets()
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_tickets"))
        )
        _ = try await client.fetchMealTickets()

        let recorded = await transport.recorded
        #expect(recorded.filter { $0 == .login }.count == 1)

        let cookies = await transport.cookies()
        // Ruby strips the Path/HttpOnly attributes, keeping name=value only.
        #expect(cookies.contains("JSESSIONID=abc123"))
    }

    @Test("reports bad credentials as a login failure, not an expired session")
    func badCredentials() async throws {
        let transport = MockTransport()
        await transport.enqueue(MockTransport.Response(status: 401, body: Data("nope".utf8)))

        let client = makeClient(transport: transport)
        let error = await captureError { _ = try await client.fetchMealTickets() }
        #expect(error == .loginFailed("GIAE rejected the credentials (HTTP 401)"))
        #expect(await client.sessionCookie() == nil)
    }

    @Test("a login that returns no cookie is a login failure")
    func loginWithoutCookie() async throws {
        let transport = MockTransport()
        await transport.enqueue(MockTransport.Response(status: 200, body: Data("{}".utf8)))

        let client = makeClient(transport: transport)
        do {
            _ = try await client.fetchMealTickets()
            Issue.record("expected a login failure")
        } catch let error as GiaeError {
            #expect(error == .loginFailed("Login returned no session cookie"))
        }
    }
}

@Suite("GiaeClient meal tickets")
struct GiaeClientTicketTests {
    @Test("skips weekends and Portuguese holidays, and keeps one ticket per day")
    func filtersAndDeduplicates() async throws {
        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_tickets"))
        )

        let client = makeClient(transport: transport)
        let tickets = try await client.fetchMealTickets()

        // 2026-10-03 Sat, 2026-10-04 Sun and 2026-10-05 (Implantação da República)
        // are dropped, and the two 2026-09-28 rows collapse to one.
        #expect(tickets.map { Self.iso($0.date) } == [
            "2026-09-28", "2026-09-29", "2026-09-30", "2026-10-01", "2026-10-02",
        ])

        let first = try #require(tickets.first)
        #expect(first.bought)
        // The second 2026-09-28 row is the vegetarian option, whose
        // descricaoprato has neither "carne" nor "peixe" and so has no dish
        // type. Rails overwrites the ticket with that row and drops the meat
        // dot; this port keeps the specific type instead of erasing it.
        #expect(first.dishType == .meat)
    }

    @Test("reads dish type, bought flag and string booleans the way the Rails app does")
    func mapsFields() async throws {
        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_tickets"))
        )

        let client = makeClient(transport: transport)
        let tickets = try await client.fetchMealTickets()

        // 2026-09-29 is "Filete de pescada": Ruby's extract_dish_type only
        // matches "carne"/"peixe", so a pescada plate has no dish type, and the
        // Swift port keeps that behaviour on purpose.
        #expect(tickets.map { $0.dishType } == [.meat, nil, nil, .fish, nil])
        #expect(tickets.map { $0.bought } == [true, false, true, true, false])
    }

    @Test("an unreadable date is dropped and counted, not guessed at")
    func unparsedDatesAreCounted() throws {
        let rows = [
            GiaeRefeicao(data: "2026-09-28", comprada: nil, descricaoprato: nil, descricaoperiodo: nil, sopa: nil, prato: nil, vegetais: nil, sobremesa: nil, pao: nil),
            GiaeRefeicao(data: "not a date", comprada: nil, descricaoprato: nil, descricaoperiodo: nil, sopa: nil, prato: nil, vegetais: nil, sobremesa: nil, pao: nil),
            GiaeRefeicao(data: "   ", comprada: nil, descricaoprato: nil, descricaoperiodo: nil, sopa: nil, prato: nil, vegetais: nil, sobremesa: nil, pao: nil),
        ]
        let calendar = GiaeClient.defaultCalendar

        // The good row survives; the other two are counted so the UI can warn
        // instead of the month quietly shrinking.
        #expect(GiaeClient.parseTickets(from: rows, calendar: calendar).count == 1)
        #expect(GiaeClient.unparsedDateCount(in: rows, calendar: calendar) == 2)
    }

    @Test("parses the date shapes GIAE sends, not just ISO days")
    func parsesLooseDateFormats() throws {
        let calendar = GiaeClient.defaultCalendar
        let expected = calendar.startOfDay(for: GiaeClient.parseDate("2026-09-28", calendar: calendar)!)
        // Ruby's Date.parse accepts all of these, and fetch_meal_details only
        // keeps a row if the date reads back, so a narrower parser would drop
        // days the Rails app shows.
        for raw in [
            "2026-09-28", "2026-09-28 00:00:00", "2026/09/28",
            "28/09/2026", "28-09-2026", "28.09.2026", "20260928",
            "2026-09-28T00:00:00Z", "2026-09-28T00:00:00.000Z",
        ] {
            let parsed = GiaeClient.parseDate(raw, calendar: calendar)
            #expect(parsed != nil, "failed to read \(raw)")
            #expect(parsed.map { calendar.startOfDay(for: $0) } == expected, "wrong day for \(raw)")
        }
        #expect(GiaeClient.parseDate("tomorrow", calendar: calendar) == nil)
    }

    private static func iso(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = GiaeClient.defaultCalendar
        formatter.timeZone = GiaeClient.defaultCalendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

@Suite("GiaeClient meal details")
struct GiaeClientDetailTests {
    @Test("labels the vegetarian menu and sorts by date then period")
    func labelsVegetarianOption() async throws {
        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_ementas"))
        )

        let client = makeClient(transport: transport)
        let details = try await client.fetchMealDetails()

        #expect(details.map { $0.period } == ["Almoço", "Almoço Vegetariano", "Jantar"])

        let normal = details[0]
        #expect(normal.soup == "Creme de legumes")
        #expect(normal.mainDish == "Carne de porco estufada com arroz agulha")
        #expect(normal.vegetables == "Salada verde")
        #expect(normal.dessert == "Fruta do dia")
        #expect(normal.bread == "Pão de mistura")

        #expect(details[1].mainDish == "Prato vegetariano de grão com legumes")
        #expect(details[1].vegetables == "Brocolos")
    }

    @Test("requests the ementas action, not the ticket action")
    func usesEmentasAction() async throws {
        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_ementas"))
        )

        let client = makeClient(transport: transport)
        _ = try await client.fetchMealDetails()

        let recorded = await transport.recorded
        #expect(recorded.contains(.refeicoes(action: "get_ementas")))
    }

    @Test("decodes refeicoes when GIAE sends it as a JSON string")
    func decodesStringEncodedArray() throws {
        let rows = try fixture("giae_refeicoes_tickets")
        let inner = try #require(
            try JSONSerialization.jsonObject(with: rows) as? [String: Any]
        )
        let refeicoes = try #require(inner["refeicoes"])
        let encoded = try #require(
            try JSONSerialization.data(withJSONObject: ["refeicoes": refeicoes])
        )

        let decoded = try GiaeClient.decodeRefeicoes(from: encoded)
        #expect(decoded.count == 9)
        #expect(decoded.first?.data == "2026-09-28")
    }
}

@Suite("GiaeClient balance")
struct GiaeClientBalanceTests {
    @Test("converts a comma decimal balance into cents")
    func parsesTopLevelBalance() throws {
        let data = Data(#"{"saldocontabilistico":"14,31"}"#.utf8)
        #expect(try GiaeClient.decodeBalance(from: data) == 1431)
    }

    @Test("reads the balance out of the nested config object")
    func parsesNestedBalance() throws {
        let data = Data(#"{"config":{"saldocontabilistico":"7,00"}}"#.utf8)
        #expect(try GiaeClient.decodeBalance(from: data) == 700)
    }

    @Test("fails clearly when the balance is missing or unparseable")
    func rejectsBadBalances() {
        #expect(throws: GiaeError.self) {
            try GiaeClient.decodeBalance(from: Data(#"{"outro":"1,00"}"#.utf8))
        }
        #expect(throws: GiaeError.self) {
            try GiaeClient.decodeBalance(from: Data(#"{"saldocontabilistico":"n/a"}"#.utf8))
        }
    }
}

@Suite("GiaeClient session failures")
struct GiaeClientSessionTests {
    @Test("a 401 mid-flight expires the session and drops the cookie")
    func unauthorizedClearsCookie() async throws {
        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(MockTransport.Response(status: 401, body: Data("{}".utf8)))

        let client = makeClient(transport: transport)
        do {
            _ = try await client.fetchMealTickets()
            Issue.record("expected the session to expire")
        } catch let error as GiaeError {
            #expect(error == .sessionExpired("GIAE session is no longer valid"))
        }
        #expect(await client.sessionCookie() == nil)
    }

    @Test("a 200 body that says the session expired is still a failure")
    func bodySignalsExpiry() async throws {
        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 200, body: Data(#"{"erro":"Sessão expirada"}"#.utf8))
        )

        let client = makeClient(transport: transport)
        do {
            _ = try await client.fetchMealTickets()
            Issue.record("expected the session to expire")
        } catch let error as GiaeError {
            #expect(error == .sessionExpired("GIAE session is no longer valid"))
        }
    }

    @Test("403 and access-denied bodies are reported as access denied")
    func accessDenied() async throws {
        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(MockTransport.Response(status: 403, body: Data("{}".utf8)))

        let client = makeClient(transport: transport)
        do {
            _ = try await client.fetchMealTickets()
            Issue.record("expected access denied")
        } catch let error as GiaeError {
            #expect(error == .accessDenied("GIAE refused the request"))
        }
    }

    @Test("other statuses keep the status code and a body excerpt")
    func unexpectedStatus() async throws {
        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 500, body: Data("server exploded".utf8))
        )

        let client = makeClient(transport: transport)
        do {
            _ = try await client.fetchMealTickets()
            Issue.record("expected an unexpected status")
        } catch let error as GiaeError {
            #expect(error == .unexpectedStatus(code: 500, body: "server exploded"))
        }
    }
}

@Suite("GiaeClient snapshot")
struct GiaeClientSnapshotTests {
    @Test("keeps the month grid even when the menus and balance fail")
    func partialFailureStillReturnsTickets() async throws {
        let transport = MockTransport()
        await transport.enqueue(loginResponse())
        await transport.enqueue(
            MockTransport.Response(status: 200, body: try fixture("giae_refeicoes_tickets"))
        )
        await transport.enqueue(MockTransport.Response(status: 500, body: Data("boom".utf8)))
        await transport.enqueue(MockTransport.Response(status: 500, body: Data("boom".utf8)))

        let client = makeClient(transport: transport)
        let snapshot = try await client.fetchSnapshot()

        #expect(snapshot.tickets.count == 5)
        #expect(snapshot.details.isEmpty)
        #expect(snapshot.balanceCents == nil)
    }

    @Test("assembles tickets, menus and the balance in one refresh")
    func fullSnapshot() async throws {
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

        let client = makeClient(transport: transport)
        let snapshot = try await client.fetchSnapshot()

        #expect(snapshot.tickets.count == 5)
        #expect(snapshot.details.count == 3)
        #expect(snapshot.balanceCents == 1431)
    }
}

@Suite("GiaeCredentials")
struct GiaeCredentialsTests {
    @Test("strips the last path segment to build the base URL")
    func derivesBaseURL() {
        let credentials = GiaeCredentials(
            username: "1",
            password: "2",
            loginURL: URL(string: "https://aemgn.giae.pt/index.html")!
        )
        #expect(credentials.baseURL.absoluteString == "https://aemgn.giae.pt")
    }

    @Test("falls back to the default school code")
    func defaultsSchoolCode() {
        let credentials = GiaeCredentials(username: "1", password: "2", schoolCode: "")
        #expect(credentials.schoolCode == GiaeCredentials.defaultSchoolCode)
        #expect(credentials.schoolCode == "161676")
    }
}

/// Midnight UTC, matching the calendar the GIAE parsing uses.
func isoDate(_ value: String) -> Date {
    let formatter = DateFormatter()
    formatter.calendar = GiaeClient.defaultCalendar
    formatter.timeZone = GiaeClient.defaultCalendar.timeZone
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.date(from: value)!
}
