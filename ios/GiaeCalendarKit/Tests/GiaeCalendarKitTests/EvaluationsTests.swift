import Foundation
import Testing

@testable import GiaeCalendarKit

/// Covers the evaluations feature end to end: the `avaliacoesaluno` parse, the
/// replace-all store semantics of `FetchAvaliacoesJob`, and the view model that
/// also fetches the photo.
@Suite("Evaluations")
struct EvaluationsTests {
    // MARK: - Parsing

    @Test("tiposavaliacoes arrives as a JSON string and is parsed")
    func parsesStringEncodedArrays() throws {
        let snapshot = try GiaeClient.parseEvaluations(
            from: try fixture("giae_avaliacoes_dados_iniciais"),
            calendar: GiaeClient.defaultCalendar
        )

        #expect(snapshot.types.count == 3)
        #expect(snapshot.types.map(\.id) == [1, 2, 3])
        #expect(snapshot.types[0].abbreviation == "1AV")
        #expect(snapshot.types[0].description == "1.a Avaliacao")
        #expect(snapshot.types[0].startDate != nil)
        // avaliacaofinal is string-encoded in the same response.
        #expect(snapshot.finalEvaluations.count == 1)
        #expect(snapshot.finalEvaluations[0].endOfYearDescription == "Transita")
        #expect(snapshot.finalEvaluations[0].isEndOfYearPositive == true)
    }

    @Test("disciplinas arrives as a real array in the same payload")
    func parsesNativeArrays() throws {
        let snapshot = try GiaeClient.parseEvaluations(
            from: try fixture("giae_avaliacoes_dados_iniciais"),
            calendar: GiaeClient.defaultCalendar
        )

        #expect(snapshot.subjects.count == 4)
        #expect(snapshot.subjects[0].id == 101)
        #expect(snapshot.subjects[0].disciplineId == 11)
        #expect(snapshot.subjects[0].order == 1)
        // The last subject has no sigla, which the Rails view falls back from.
        #expect(snapshot.subjects[3].abbreviation == nil)
        #expect(snapshot.subjects[3].description == "Educacao Fisica")
    }

    @Test("guidutente comes from the first row that has one")
    func extractsGuidutente() throws {
        let snapshot = try GiaeClient.parseEvaluations(
            from: try fixture("giae_avaliacoes_dados_iniciais"),
            calendar: GiaeClient.defaultCalendar
        )

        // Row 1 has a whitespace-only guid, which Ruby treats as blank.
        #expect(snapshot.userGuid == "0EA4F2C1-88B0-4A11-9C0E-1D2B3C4D5E6F")
    }

    @Test("an empty response is not an error")
    func parsesEmptyResponse() throws {
        let snapshot = try GiaeClient.parseEvaluations(
            from: Data(#"{"tiposavaliacoes": [], "disciplinas": [], "avaliacoesnc": [], "avaliacaofinal": []}"#.utf8),
            calendar: GiaeClient.defaultCalendar
        )

        #expect(snapshot.types.isEmpty)
        #expect(snapshot.subjects.isEmpty)
        #expect(snapshot.evaluations.isEmpty)
        #expect(snapshot.finalEvaluations.isEmpty)
        #expect(snapshot.userGuid == nil)
    }

    @Test("absent fields decode as empty rather than throwing")
    func parsesMissingFields() throws {
        let snapshot = try GiaeClient.parseEvaluations(
            from: Data("{}".utf8),
            calendar: GiaeClient.defaultCalendar
        )
        #expect(snapshot.types.isEmpty)
    }

    // MARK: - Store

    @Test("marks pointing at an unknown subject or period are dropped")
    func dropsOrphanMarks() async throws {
        let store = InMemoryEvaluationStore()
        let childID = UUID()
        let snapshot = try GiaeClient.parseEvaluations(
            from: try fixture("giae_avaliacoes_dados_iniciais"),
            calendar: GiaeClient.defaultCalendar
        )

        _ = try await store.replaceEvaluations(snapshot, for: childID)
        let overview = try #require(await store.latestOverview(for: childID))

        // Ruby's `next unless subject && eval_type` drops idavaliacao 9008
        // (subject 999 is absent) and 9009 (period 42 is absent).
        let math = try #require(overview.rows.first { $0.id == 101 })
        #expect(math.marks.keys.sorted() == [1, 2, 3])
        #expect(math.marks.count == 3)
        // 9001-9007 survive; 9008 and 9009 are dropped.
        #expect(overview.rows.flatMap(\.marks.values).count == 7)
    }

    @Test("columns follow period start date and rows follow subject order")
    func ordersColumnsAndRows() async throws {
        let store = InMemoryEvaluationStore()
        let childID = UUID()
        let snapshot = try GiaeClient.parseEvaluations(
            from: try fixture("giae_avaliacoes_dados_iniciais"),
            calendar: GiaeClient.defaultCalendar
        )

        _ = try await store.replaceEvaluations(snapshot, for: childID)
        let overview = try #require(await store.latestOverview(for: childID))

        #expect(overview.columns.map(\.id) == [1, 2, 3])
        #expect(overview.rows.map(\.id) == [101, 102, 103, 104])
    }

    @Test("the school year label turns over in September")
    func derivesSchoolYearLabel() async throws {
        let store = InMemoryEvaluationStore()
        let childID = UUID()
        let snapshot = try GiaeClient.parseEvaluations(
            from: try fixture("giae_avaliacoes_dados_iniciais"),
            calendar: GiaeClient.defaultCalendar
        )

        // Earliest period starts 2025-09-15, so the year is 2025/2026.
        let label = try await store.replaceEvaluations(snapshot, for: childID)
        #expect(label == "2025/2026")
    }

    @Test("a refresh with no periods leaves the stored year alone")
    func emptyTypesDoesNotWipe() async throws {
        let store = InMemoryEvaluationStore()
        let childID = UUID()

        let snapshot = try GiaeClient.parseEvaluations(
            from: try fixture("giae_avaliacoes_dados_iniciais"),
            calendar: GiaeClient.defaultCalendar
        )
        _ = try await store.replaceEvaluations(snapshot, for: childID)

        // Ruby bails with `next if tipos.empty?`.
        _ = try await store.replaceEvaluations(
            GiaeEvaluationsSnapshot(types: [], subjects: [], evaluations: [], finalEvaluations: [], userGuid: nil),
            for: childID
        )

        let overview = try #require(await store.latestOverview(for: childID))
        #expect(overview.rows.count == 4)
        #expect(overview.schoolYearLabel == "2025/2026")
    }

    @Test("a second refresh replaces rather than duplicates")
    func replacesOnSecondRefresh() async throws {
        let store = InMemoryEvaluationStore()
        let childID = UUID()
        let snapshot = try GiaeClient.parseEvaluations(
            from: try fixture("giae_avaliacoes_dados_iniciais"),
            calendar: GiaeClient.defaultCalendar
        )

        _ = try await store.replaceEvaluations(snapshot, for: childID)
        _ = try await store.replaceEvaluations(snapshot, for: childID)

        let overview = try #require(await store.latestOverview(for: childID))
        #expect(overview.rows.count == 4)
        #expect(overview.columns.count == 3)
    }

    // MARK: - Grade colours

    @Test("grade colours match the grade_color helper")
    func mapsGradeStyles() {
        #expect(GradeStyle(grade: "MB") == .veryPositive)
        #expect(GradeStyle(grade: "B") == .positive)
        #expect(GradeStyle(grade: "S") == .satisfactory)
        #expect(GradeStyle(grade: "I") == .insufficient)
        #expect(GradeStyle(grade: "NS") == .notSatisfactory)
        #expect(GradeStyle(grade: "NM") == .other)
        #expect(GradeStyle(grade: nil) == .other)
        // Ruby upcases and strips before matching.
        #expect(GradeStyle(grade: " mb ") == .veryPositive)
    }

    // MARK: - Client

    @Test("fetchEvaluations posts get_dados_iniciais after logging in")
    func fetchesEvaluations() async throws {
        let transport = MockTransport()
        await transport.enqueue(.init(status: 200, body: Data(), setCookie: ["token=abc"]))
        await transport.enqueue(.init(status: 200, body: try fixture("giae_avaliacoes_dados_iniciais")))

        let client = makeClient(transport: transport)
        let snapshot = try await client.fetchEvaluations()

        #expect(snapshot.types.count == 3)
        #expect(await transport.recorded == [.login, .avaliacoes])
        #expect(await transport.bodies().last?.contains("get_dados_iniciais") == true)
    }

    @Test("the photo URL embeds the card number and the guid")
    func fetchesPhoto() async throws {
        let transport = MockTransport()
        await transport.enqueue(.init(status: 200, body: Data(), setCookie: ["token=abc"]))
        await transport.enqueue(.init(status: 200, body: try fixture("giae_avaliacoes_dados_iniciais")))

        let client = makeClient(transport: transport, username: "1234567890")
        let snapshot = try await client.fetchEvaluations()

        await transport.enqueue(.init(status: 200, body: Data([0xFF, 0xD8, 0xFF, 0xE0])))
        let photo = try await client.fetchUserPhotoData(.guid(snapshot.userGuid ?? ""))

        #expect(photo == Data([0xFF, 0xD8, 0xFF, 0xE0]))
        #expect(await transport.recorded.last == .photo)
        let path = try #require(await transport.requests.last?.url?.path)
        #expect(path == "/temp_files/fotos_utentes/1234567890_0EA4F2C1-88B0-4A11-9C0E-1D2B3C4D5E6F.jpg")
    }

    @Test("a 404 on the photo is nil, not a thrown error")
    func photoNotFoundIsNil() async throws {
        let transport = MockTransport()
        await transport.enqueue(.init(status: 200, body: Data(), setCookie: ["token=abc"]))
        await transport.enqueue(.init(status: 200, body: try fixture("giae_avaliacoes_dados_iniciais")))

        let client = makeClient(transport: transport)
        _ = try await client.fetchEvaluations()

        await transport.enqueue(.init(status: 404, body: Data()))
        let photo = try await client.fetchUserPhotoData(.guid("abc"))
        #expect(photo == nil)
    }

    @Test("an empty guid skips the request")
    func photoSkippedForEmptyGuid() async throws {
        let transport = MockTransport()
        await transport.enqueue(.init(status: 200, body: Data(), setCookie: ["token=abc"]))
        await transport.enqueue(.init(status: 200, body: try fixture("giae_avaliacoes_dados_iniciais")))

        let client = makeClient(transport: transport)
        _ = try await client.fetchEvaluations()

        let photo = try await client.fetchUserPhotoData(.guid("   "))
        #expect(photo == nil)
        // Login plus the avaliacoes call, and no photo request at all.
        #expect(await transport.recorded == [.login, .avaliacoes])
    }

    // MARK: - View model

    @MainActor
    @Test("a refresh stores the grades and the photo")
    func refreshStoresGradesAndPhoto() async throws {
        let transport = MockTransport()
        await transport.enqueue(.init(status: 200, body: Data(), setCookie: ["token=abc"]))
        await transport.enqueue(.init(status: 200, body: try fixture("giae_avaliacoes_dados_iniciais")))
        await transport.enqueue(.init(status: 200, body: Data([0xFF, 0xD8, 0xFF, 0xE0])))

        let childID = UUID()
        let credentialID = UUID()
        let directory = InMemoryChildDirectory(children: [
            ChildSummary(id: childID, credentialID: credentialID, displayName: "Ana"),
        ])
        let store = InMemoryEvaluationStore()
        let credentials = InMemoryCredentialStore(values: [
            credentialID: GiaeCredentials(username: "1234567890", password: "1234"),
        ])

        let viewModel = EvaluationsViewModel(
            store: store,
            directory: directory,
            credentials: credentials,
            clientFactory: EvaluationClientFactory { GiaeClient(credentials: $0, transport: transport) }
        )
        await viewModel.load(for: childID)

        #expect(await viewModel.refresh() == true)
        #expect(viewModel.schoolYearLabel == "2025/2026")
        #expect(viewModel.hasData)
        #expect(viewModel.overview?.rows.count == 4)
        #expect(viewModel.errorMessage == nil)
        #expect(await store.photoData(for: childID) == Data([0xFF, 0xD8, 0xFF, 0xE0]))
    }

    @MainActor
    @Test("a failed photo fetch does not lose the grades")
    func photoFailureIsNotFatal() async throws {
        let transport = MockTransport()
        await transport.enqueue(.init(status: 200, body: Data(), setCookie: ["token=abc"]))
        await transport.enqueue(.init(status: 200, body: try fixture("giae_avaliacoes_dados_iniciais")))
        await transport.enqueue(.init(status: 500, body: Data()))

        let childID = UUID()
        let credentialID = UUID()
        let directory = InMemoryChildDirectory(children: [
            ChildSummary(id: childID, credentialID: credentialID, displayName: "Ana"),
        ])
        let store = InMemoryEvaluationStore()
        let credentials = InMemoryCredentialStore(values: [
            credentialID: GiaeCredentials(username: "1234567890", password: "1234"),
        ])

        let viewModel = EvaluationsViewModel(
            store: store,
            directory: directory,
            credentials: credentials,
            clientFactory: EvaluationClientFactory { GiaeClient(credentials: $0, transport: transport) }
        )
        await viewModel.load(for: childID)

        #expect(await viewModel.refresh() == true)
        #expect(viewModel.overview?.rows.count == 4)
        #expect(viewModel.errorMessage == nil)
        #expect(await store.photoData(for: childID) == nil)
    }

    @MainActor
    @Test("an expired session is retried once")
    func retriesAfterSessionExpiry() async throws {
        let transport = MockTransport()
        await transport.enqueue(.init(status: 200, body: Data(), setCookie: ["token=abc"]))
        await transport.enqueue(.init(status: 200, body: Data("{\"error\":\"sessao expirada\"}".utf8)))
        await transport.enqueue(.init(status: 200, body: Data(), setCookie: ["token=def"]))
        await transport.enqueue(.init(status: 200, body: try fixture("giae_avaliacoes_dados_iniciais")))
        await transport.enqueue(.init(status: 404, body: Data()))

        let childID = UUID()
        let credentialID = UUID()
        let directory = InMemoryChildDirectory(children: [
            ChildSummary(id: childID, credentialID: credentialID, displayName: "Ana"),
        ])
        let credentials = InMemoryCredentialStore(values: [
            credentialID: GiaeCredentials(username: "1234567890", password: "1234"),
        ])

        let viewModel = EvaluationsViewModel(
            store: InMemoryEvaluationStore(),
            directory: directory,
            credentials: credentials,
            clientFactory: EvaluationClientFactory { GiaeClient(credentials: $0, transport: transport) }
        )
        await viewModel.load(for: childID)

        #expect(await viewModel.refresh() == true)
        #expect(viewModel.overview?.rows.count == 4)
        #expect(await transport.recorded == [.login, .avaliacoes, .login, .avaliacoes, .photo])
    }

    @MainActor
    @Test("a bad PIN surfaces the login error")
    func reportsLoginFailure() async throws {
        let transport = MockTransport()
        await transport.enqueue(.init(status: 401, body: Data()))

        let childID = UUID()
        let credentialID = UUID()
        let directory = InMemoryChildDirectory(children: [
            ChildSummary(id: childID, credentialID: credentialID, displayName: "Ana"),
        ])
        let credentials = InMemoryCredentialStore(values: [
            credentialID: GiaeCredentials(username: "1234567890", password: "9999"),
        ])

        let viewModel = EvaluationsViewModel(
            store: InMemoryEvaluationStore(),
            directory: directory,
            credentials: credentials,
            clientFactory: EvaluationClientFactory { GiaeClient(credentials: $0, transport: transport) }
        )
        await viewModel.load(for: childID)

        #expect(await viewModel.refresh() == false)
        #expect(viewModel.errorMessage != nil)
        #expect(viewModel.overview == nil)
    }

    @MainActor
    @Test("with no child there is nothing to refresh")
    func refreshWithoutChild() async throws {
        let viewModel = EvaluationsViewModel(
            store: InMemoryEvaluationStore(),
            directory: InMemoryChildDirectory(),
            credentials: InMemoryCredentialStore()
        )
        await viewModel.load(for: nil)

        #expect(viewModel.hasData == false)
        #expect(await viewModel.refresh() == false)
    }
}
