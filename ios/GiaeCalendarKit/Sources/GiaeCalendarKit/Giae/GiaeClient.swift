import Foundation

/// A meal ticket for one date, the equivalent of a `meal_tickets` row.
public struct MealTicket: Sendable, Equatable, Identifiable {
    public let date: Date
    public let bought: Bool
    public let dishType: DishType?

    public var id: Date { date }

    public init(date: Date, bought: Bool, dishType: DishType?) {
        self.date = date
        self.bought = bought
        self.dishType = dishType
    }
}

/// One menu line for a date, the equivalent of a `meal_details` row. The
/// `period` keeps the normal and vegetarian menus apart, the same uniqueness
/// rule the Rails model enforces on `[child_id, period]`.
public struct MealDetail: Sendable, Equatable, Identifiable {
    public let date: Date
    public let period: String
    public let soup: String?
    public let mainDish: String?
    public let vegetables: String?
    public let dessert: String?
    public let bread: String?

    public var id: String { "\(date.timeIntervalSince1970)-\(period)" }

    public init(
        date: Date,
        period: String,
        soup: String? = nil,
        mainDish: String? = nil,
        vegetables: String? = nil,
        dessert: String? = nil,
        bread: String? = nil
    ) {
        self.date = date
        self.period = period
        self.soup = soup
        self.mainDish = mainDish
        self.vegetables = vegetables
        self.dessert = dessert
        self.bread = bread
    }
}

/// What one refresh pulls: the month's tickets, that month's menus, and the
/// card balance.
public struct MealSnapshot: Sendable, Equatable {
    public var tickets: [MealTicket]
    public var details: [MealDetail]
    public var balanceCents: Int?
    /// Rows GIAE sent whose date could not be read. They are dropped rather
    /// than guessed at, but the count is surfaced so a payload change shows up
    /// as a warning instead of quietly shrinking the month.
    public var unparsedRowCount: Int

    public init(
        tickets: [MealTicket],
        details: [MealDetail],
        balanceCents: Int?,
        unparsedRowCount: Int = 0
    ) {
        self.tickets = tickets
        self.details = details
        self.balanceCents = balanceCents
        self.unparsedRowCount = unparsedRowCount
    }
}

/// Port of `GiaeScraperService`.
///
/// Actor-isolated so the session cookie cannot be read and written concurrently
/// by two refreshes; `withSession` also serialises a re-login if a cookie turns
/// out to be stale.
public actor GiaeClient {
    private let credentials: GiaeCredentials
    private let transport: any GiaeTransport
    private let calendar: Calendar
    private var cookie: String?

    public init(
        credentials: GiaeCredentials,
        transport: any GiaeTransport = URLSessionTransport(),
        calendar: Calendar = GiaeClient.defaultCalendar
    ) {
        self.credentials = credentials
        self.transport = transport
        self.calendar = calendar
    }

    public static let defaultCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    /// A cookie captured by a previous login, so a refresh can skip the login
    /// round trip the way `GiaeSessionManager` does.
    public func adoptSessionCookie(_ cookie: String?) {
        self.cookie = cookie
    }

    public func sessionCookie() -> String? { cookie }

    // MARK: - Public API

    /// Everything the calendar screen needs for one child.
    public func fetchSnapshot() async throws -> MealSnapshot {
        try await ensureLoggedIn()

        let refeicoes = try await fetchRefeicoesCompra()
        let details: [MealDetail]
        do {
            details = try await fetchMealDetails()
        } catch {
            // The Rails job logs and continues when details fail; a month grid
            // without menus beats no month grid at all.
            details = []
        }
        let cents = try? await fetchBalanceCents()

        let tickets = Self.parseTickets(from: refeicoes, calendar: calendar)
        let unparsed = Self.unparsedDateCount(in: refeicoes, calendar: calendar)

        return MealSnapshot(
            tickets: tickets,
            details: details,
            balanceCents: cents,
            unparsedRowCount: unparsed
        )
    }

    public func fetchMealTickets() async throws -> [MealTicket] {
        try await ensureLoggedIn()
        return Self.parseTickets(from: try await fetchRefeicoesCompra(), calendar: calendar)
    }

    public func fetchMealDetails() async throws -> [MealDetail] {
        try await ensureLoggedIn()
        let refeicoes = try await fetchRefeicoes(action: "get_ementas")
        return Self.parseDetails(from: refeicoes, calendar: calendar)
    }

    /// Port of `fetch_info`: the child's real name, their school, and the
    /// `fotoutente` filename the photo URL is derived from.
    ///
    /// Rails calls this during login, before the first meal request, so the
    /// child row is populated even if a later request fails.
    public func fetchChildInfo() async throws -> GiaeChildInfo {
        try await ensureLoggedIn()

        let url = credentials.baseURL
            .appending(path: "/cgi-bin/webgiae2.exe/infoconfwebsite")
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "app", value: "giae")]
        guard let finalURL = components.url else {
            throw GiaeError.transport("could not build the infoconfwebsite URL")
        }

        let (data, response) = try await transport.send(
            try makeGetRequest(url: finalURL, authenticated: true)
        )

        if response.statusCode == 401 || Self.looksLikeSessionExpiry(String(data: data, encoding: .utf8) ?? "") {
            cookie = nil
            throw GiaeError.sessionExpired("GIAE session is no longer valid")
        }
        if response.statusCode == 403 {
            throw GiaeError.accessDenied("GIAE refused the request")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw GiaeError.unexpectedStatus(
                code: response.statusCode,
                body: String(data: data, encoding: .utf8)?.prefix(200).description ?? ""
            )
        }

        return Self.parseChildInfo(from: data)
    }

    static func parseChildInfo(from data: Data) -> GiaeChildInfo {
        struct Info: Decodable {
            var nomeutilizador: String?
            var nomeescola: String?
            var fotoutente: String?
        }
        guard let info = try? JSONDecoder().decode(Info.self, from: data) else {
            return GiaeChildInfo(userName: nil, schoolName: nil, photoFileName: nil)
        }
        return GiaeChildInfo(
            userName: Self.nonEmpty(info.nomeutilizador),
            schoolName: Self.nonEmpty(info.nomeescola),
            photoFileName: Self.nonEmpty(info.fotoutente)
        )
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// Port of `extract_guidutente_from_fotoutente`: GIAE names the photo
    /// `<something>_<guid>.<ext>`, and the guid is what the URL needs.
    static func extractGuidutente(fromPhotoFileName fileName: String?) -> String? {
        guard let fileName = nonEmpty(fileName) else { return nil }
        let base = (fileName as NSString).lastPathComponent
        guard let underscore = base.lastIndex(of: "_") else { return nil }
        let tail = base[base.index(after: underscore)...]
        let guid = (tail as NSString).deletingPathExtension
        return nonEmpty(guid)
    }

    /// Port of `fetch_avaliacoes`. The Rails job reuses the login session and
    /// reads the same `avaliacoesaluno` endpoint, so this needs a logged-in
    /// cookie first.
    public func fetchEvaluations() async throws -> GiaeEvaluationsSnapshot {
        try await ensureLoggedIn()

        let data = try await post(path: "/cgi-bin/webgiae2.exe/avaliacoesaluno", json: [
            "acao": GiaeJSONValue.string("get_dados_iniciais"),
        ])

        return try Self.parseEvaluations(from: data, calendar: calendar)
    }

    /// Port of `fetch_foto_utente`.
    ///
    /// Ruby builds two different URLs and the distinction matters: when GIAE
    /// hands over a `fotoutente` filename that path is the photo, and the
    /// `fotos_utentes` pattern is only synthesised when it does not. The photo
    /// lives on a different host and is public, so it needs no cookie, but the
    /// filename embeds the card number, exactly as in Ruby.
    public func fetchUserPhotoData(_ reference: GiaePhotoReference) async throws -> Data? {
        // An empty reference means the child has no photo. Callers already treat
        // a nil photo as normal, so skipping the request is cheaper and avoids
        // making every caller catch an error that is really just an absence.
        guard !reference.isEmpty else { return nil }

        let url = try reference.url(photoHost: Self.photoHost, username: credentials.username)

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        request.setValue(credentials.loginURL.absoluteString, forHTTPHeaderField: "Referer")

        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode), !data.isEmpty else { return nil }
        return data
    }

    /// Which of the two Ruby URLs to build. `fetch_info` can only produce
    /// `.fileName`, while the `avaliacoesaluno` payload only carries the guid.
    static func photoReference(for info: GiaeChildInfo) -> GiaePhotoReference? {
        if let fileName = info.photoFileName {
            return .fileName(fileName)
        }
        return nil
    }

    /// `aemgn.giae.pt` is not derived from `loginURL`'s path, and Ruby hardcodes
    /// it as a constant.
    static let photoHost = URL(string: "https://aemgn.giae.pt")!

    public func fetchBalanceCents() async throws -> Int {
        try await ensureLoggedIn()
        let data = try await post(path: "/cgi-bin/webgiae2.exe/refeicoes", json: [
            "idsetorconta": GiaeJSONValue.int(0),
            "acao": GiaeJSONValue.string("get_refeicoes_compra"),
        ])
        return try Self.decodeBalance(from: data)
    }

    /// How many rows `parseDate` cannot read, used to surface a warning.
    static func unparsedDateCount(in refeicoes: [GiaeRefeicao], calendar: Calendar) -> Int {
        refeicoes.filter { parseDate($0.data, calendar: calendar) == nil }.count
    }

    // MARK: - Parsing (static so tests exercise it without a transport)

    /// Mirrors `fetch_refeicoes_compra`: drop weekends and national holidays,
    /// then keep one ticket per date, because GIAE returns a normal and a
    /// vegetarian option for the same day.
    ///
    /// This deliberately does **not** reproduce one Rails quirk. Ruby builds
    /// `results` with both rows and then `find_or_initialize_by(date:)`
    /// overwrites the same record, so the vegetarian row wins and its
    /// `descricaoprato` ("Prato vegetariano de grão") contains neither "carne"
    /// nor "peixe". A day whose main course is "Carne de porco estufada"
    /// therefore loses its meat dot in the Rails grid. Merging instead of
    /// overwriting keeps the dot: the more specific dish type survives, and
    /// `bought` is true if either option was bought.
    static func parseTickets(from refeicoes: [GiaeRefeicao], calendar: Calendar) -> [MealTicket] {
        var byDate: [Date: MealTicket] = [:]

        for refeicao in refeicoes {
            guard let date = Self.parseDate(refeicao.data, calendar: calendar) else { continue }
            let day = calendar.startOfDay(for: date)
            guard !PortugueseHolidays.isWeekend(day) else { continue }
            guard !PortugueseHolidays.isHoliday(day) else { continue }

            let bought = refeicao.comprada?.value ?? false
            let dishType = refeicao.dishType
            if let existing = byDate[day] {
                byDate[day] = MealTicket(
                    date: day,
                    bought: existing.bought || bought,
                    // `extract_dish_type` returns nil for anything that is not
                    // beef or fish, so a nil from one option must not erase the
                    // other option's type.
                    dishType: existing.dishType ?? dishType
                )
            } else {
                byDate[day] = MealTicket(date: day, bought: bought, dishType: dishType)
            }
        }

        return byDate.values.sorted { $0.date < $1.date }
    }

    /// Mirrors `fetch_meal_details`: group by date, label the vegetarian row.
    static func parseDetails(from refeicoes: [GiaeRefeicao], calendar: Calendar) -> [MealDetail] {
        var details: [MealDetail] = []

        for refeicao in refeicoes {
            guard let date = Self.parseDate(refeicao.data, calendar: calendar) else { continue }
            var period = (refeicao.descricaoperiodo ?? "").trimmingCharacters(in: .whitespaces)
            if refeicao.isVegetarian {
                period = period.isEmpty ? "Vegetariano" : "\(period) Vegetariano"
            }

            details.append(
                MealDetail(
                    date: calendar.startOfDay(for: date),
                    period: period,
                    soup: refeicao.sopa,
                    mainDish: refeicao.prato,
                    vegetables: refeicao.vegetais,
                    dessert: refeicao.sobremesa,
                    bread: refeicao.pao
                )
            )
        }

        return details.sorted { ($0.date, $0.period) < ($1.date, $1.period) }
    }

    /// Port of the parsing half of `fetch_avaliacoes`.
    ///
    /// Rows whose key is missing are dropped here because they cannot be stored
    /// at all; rows whose *subject* or *type* merely has no match are kept, and
    /// the store drops them, which is where Ruby's `next unless subject &&
    /// eval_type` runs.
    static func parseEvaluations(from data: Data, calendar: Calendar) throws -> GiaeEvaluationsSnapshot {
        let envelope: GiaeDadosIniciaisEnvelope
        do {
            envelope = try JSONDecoder().decode(GiaeDadosIniciaisEnvelope.self, from: data)
        } catch {
            throw GiaeError.decoding("could not read avaliacoes: \(error.localizedDescription)")
        }

        let types: [GiaeEvaluationType] = (envelope.tiposavaliacoes?.value ?? [])
            .compactMap { raw in
                guard let id = raw.idtipoavaliacao?.value else { return nil }
                return GiaeEvaluationType(
                    id: id,
                    description: raw.descricao,
                    abbreviation: raw.sigla,
                    startDate: raw.datainicio.flatMap { parseDate($0, calendar: calendar) }
                )
            }

        let subjects: [GiaeSubject] = (envelope.disciplinas?.value ?? [])
            .compactMap { raw in
                guard let id = raw.idmatriculadisciplina?.value else { return nil }
                return GiaeSubject(
                    id: id,
                    disciplineId: raw.iddisciplina?.value,
                    abbreviation: raw.sigla,
                    description: raw.descricao,
                    order: raw.ordem?.value
                )
            }

        let rawEvaluations = envelope.avaliacoesnc?.value ?? []

        // `extract_guidutente`: the first row that carries one.
        let guid = rawEvaluations
            .compactMap { $0.guidutente?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }

        let evaluations = rawEvaluations.map { raw in
            GiaeEvaluation(
                id: raw.idavaliacao?.value,
                subjectId: raw.idmatriculadisciplina?.value,
                typeId: raw.idtipoavaliacao?.value,
                date: raw.data.flatMap { parseDate($0, calendar: calendar) },
                grade: raw.avaliacao,
                gradeDescription: raw.avaliacaodescricao,
                isPositive: raw.positiva?.value,
                item: raw.alinea,
                itemDescription: raw.alineadescricao,
                userGuid: raw.guidutente
            )
        }

        let finalEvaluations = (envelope.avaliacaofinal?.value ?? []).map { raw in
            GiaeFinalEvaluation(
                enrollmentId: raw.idmatricula?.value,
                endOfYearDescription: raw.descricaorfa,
                isEndOfYearPositive: raw.positivorfa?.value,
                endOfCycleDescription: raw.descricaorfc,
                isEndOfCyclePositive: raw.positivorfc?.value
            )
        }

        return GiaeEvaluationsSnapshot(
            types: types,
            subjects: subjects,
            evaluations: evaluations,
            finalEvaluations: finalEvaluations,
            userGuid: guid
        )
    }

    /// Mirrors `fetch_saldo_disponivel`: the balance arrives as a formatted
    /// string ("14,31"), sometimes nested under `config`.
    static func decodeBalance(from data: Data) throws -> Int {
        struct Response: Decodable {
            struct Config: Decodable {
                let saldocontabilistico: String?
            }
            let saldocontabilistico: String?
            let config: Config?
        }

        let response = try JSONDecoder().decode(Response.self, from: data)
        guard let raw = response.saldocontabilistico ?? response.config?.saldocontabilistico else {
            throw GiaeError.decoding("saldocontabilistico missing from the balance response")
        }

        let normalized = raw.filter { $0.isNumber || $0 == "," }.replacingOccurrences(of: ",", with: ".")
        guard let euros = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else {
            throw GiaeError.decoding("balance \(raw) is not a number")
        }
        return NSDecimalNumber(decimal: euros * 100).intValue
    }

    /// GIAE sends `2026-09-29`, sometimes with a time component.
    /// Ruby's `Date.parse` is far more forgiving than any single `DateFormat`,
    /// and `fetch_meal_details` in Ruby lets a `Date::Error` abort the whole
    /// response. Rather than drop a whole month, every format GIAE has been seen
    /// to send is tried before giving up.
    static func parseDate(_ raw: String, calendar: Calendar) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // A date with a trailing zone, as sent by some `avaliacoes` rows.
        for style: ISO8601DateFormatter.Options in [
            [.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds],
        ] {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = style
            formatter.timeZone = calendar.timeZone
            if let date = formatter.date(from: trimmed) { return date }
        }

        let formats = [
            "yyyy-MM-dd", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm",
            "yyyy/MM/dd", "dd/MM/yyyy", "dd-MM-yyyy", "dd.MM.yyyy", "yyyyMMdd",
        ]
        for format in formats {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) {
                return date
            }
        }
        return nil
    }

    // MARK: - Session

    private func ensureLoggedIn() async throws {
        guard cookie == nil else { return }
        try await login()
    }

    private func login() async throws {
        let payload: [String: GiaeJSONValue] = [
            "modo": .string("manual"),
            "escola": .string(credentials.schoolCode),
            "nrcartao": .string(credentials.username),
            "codigo": .string(credentials.password),
            "urlrecuperacao": .string(credentials.loginURL.absoluteString),
        ]

        let (data, response) = try await transport.send(
            try makeRequest(path: "/cgi-bin/webgiae2.exe/loginv2", json: payload, authenticated: false)
        )

        // Rails checks the 401 first, so a bad PIN never looks like an expired
        // session.
        if response.statusCode == 401 {
            throw GiaeError.loginFailed("GIAE rejected the credentials (HTTP 401)")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw GiaeError.unexpectedStatus(
                code: response.statusCode,
                body: String(data: data, encoding: .utf8)?.prefix(200).description ?? ""
            )
        }

        guard let cookie = Self.extractCookie(from: response) else {
            throw GiaeError.loginFailed("Login returned no session cookie")
        }
        self.cookie = cookie
    }

    /// `extract_cookies` in Ruby: keep the `name=value` pair of every
    /// `Set-Cookie` header and drop the attributes (`Path`, `HttpOnly`,
    /// `Expires`). `HTTPCookie` does the folding right, which matters because
    /// `Expires=Wed, 09 Jun 2027` contains a comma and splitting on commas
    /// would truncate it.
    static func extractCookie(from response: HTTPURLResponse) -> String? {
        var fields: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            if let key = key as? String, let value = value as? String {
                fields[key] = value
            }
        }

        if let url = response.url {
            let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
            if !cookies.isEmpty {
                return cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            }
        }

        // Fallback: at least one `token=value` pair is present.
        guard let raw = fields["set-cookie"] ?? fields["Set-Cookie"], !raw.isEmpty else {
            return nil
        }
        let pairs = raw
            .components(separatedBy: ",")
            .map { $0.components(separatedBy: ";").first ?? $0 }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.contains("=") }
        return pairs.isEmpty ? nil : pairs.joined(separator: "; ")
    }

    private func fetchRefeicoesCompra() async throws -> [GiaeRefeicao] {
        try await fetchRefeicoes(action: "get_refeicoes_compra")
    }

    /// Both the ticket list (`get_refeicoes_compra`) and the menus
    /// (`get_ementas`) arrive on the same endpoint under a different `acao`.
    private func fetchRefeicoes(action: String) async throws -> [GiaeRefeicao] {
        let data = try await post(path: "/cgi-bin/webgiae2.exe/refeicoes", json: [
            "idsetorconta": GiaeJSONValue.int(0),
            "acao": GiaeJSONValue.string(action),
        ])
        return try Self.decodeRefeicoes(from: data)
    }

    /// `parse_refeicoes` in Ruby: `refeicoes` arrives either as a JSON array or
    /// as a JSON-encoded string, and GIAE is not consistent about which.
    static func decodeRefeicoes(from data: Data) throws -> [GiaeRefeicao] {
        struct Envelope: Decodable {
            let refeicoes: RefeicaoField?
        }
        // `refeicoes` is either an array or a JSON-encoded string, so it needs
        // its own wrapper to defer to `GiaeJSON.array`.
        struct RefeicaoField: Decodable {
            let value: [GiaeRefeicao]
            init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let items = try? container.decode([GiaeRefeicao].self) {
                    value = items
                } else if let string = try? container.decode(String.self) {
                    value = try JSONDecoder().decode([GiaeRefeicao].self, from: Data(string.utf8))
                } else {
                    value = []
                }
            }
        }

        do {
            return try JSONDecoder().decode(Envelope.self, from: data).refeicoes?.value ?? []
        } catch {
            throw GiaeError.decoding("could not read refeicoes: \(error.localizedDescription)")
        }
    }

    private func post(path: String, json: [String: GiaeJSONValue]) async throws -> Data {
        let (data, response) = try await transport.send(
            try makeRequest(path: path, json: json, authenticated: true)
        )

        let body = String(data: data, encoding: .utf8) ?? ""

        if response.statusCode == 401 || Self.looksLikeSessionExpiry(body) {
            // Drop the cookie so the next attempt logs in from scratch.
            cookie = nil
            throw GiaeError.sessionExpired("GIAE session is no longer valid")
        }
        if response.statusCode == 403 || Self.looksLikeAccessDenied(body) {
            throw GiaeError.accessDenied("GIAE refused the request")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw GiaeError.unexpectedStatus(code: response.statusCode, body: String(body.prefix(200)))
        }

        return data
    }

    /// GIAE signals an expired session with a 200 and a message body, so the
    /// body has to be inspected too.
    static func looksLikeSessionExpiry(_ body: String) -> Bool {
        let lowered = body.lowercased()
        return [
            "sessao expirada", "session expired", "sessão expirada",
            "nao autenticado", "não autenticado", "not authenticated",
        ].contains { lowered.contains($0) }
    }

    static func looksLikeAccessDenied(_ body: String) -> Bool {
        let lowered = body.lowercased()
        return [
            "access denied", "acesso negado", "proibido", "forbidden", "unauthorized",
        ].contains { lowered.contains($0) }
    }

    // MARK: - Requests

    private func makeGetRequest(url: URL, authenticated: Bool) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        request.setValue(credentials.loginURL.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")

        if authenticated {
            guard let cookie else {
                throw GiaeError.sessionExpired("no GIAE session available")
            }
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        return request
    }

    private func makeRequest(
        path: String,
        json: [String: GiaeJSONValue],
        authenticated: Bool
    ) throws -> URLRequest {
        var request = URLRequest(url: credentials.baseURL.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        request.setValue(credentials.loginURL.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue(credentials.baseURL.absoluteString, forHTTPHeaderField: "Origin")

        if authenticated {
            guard let cookie else {
                throw GiaeError.sessionExpired("no GIAE session available")
            }
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }

        request.httpBody = try JSONEncoder().encode(json)
        return request
    }
}

/// The handful of JSON scalar types GIAE's bodies use, so request payloads stay
/// typed instead of going through `Any`.
public enum GiaeJSONValue: Encodable, Sendable {
    case string(String)
    case int(Int)
    case bool(Bool)

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        }
    }
}
