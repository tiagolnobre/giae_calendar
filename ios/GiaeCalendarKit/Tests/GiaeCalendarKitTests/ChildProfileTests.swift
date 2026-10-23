import Foundation
import Testing

@testable import GiaeCalendarKit

/// `fetch_info` fills in the child's real name, school and photo, which the nav
/// bar shows. Rails reads it at login; the iOS app reads it during refresh.
@Suite("Child profile")
struct ChildProfileTests {
    @Test("the child's real name and school come from infoconfwebsite")
    func parsesChildInfo() throws {
        let info = GiaeClient.parseChildInfo(from: try fixture("giae_child_info"))

        #expect(info.userName == "Ana Silva")
        #expect(info.schoolName == "Escola Basilio Delgado")
        #expect(info.photoFileName?.hasSuffix(".jpg") == true)
    }

    @Test("blank fields become nil rather than empty strings")
    func treatsBlankAsNil() throws {
        let info = GiaeClient.parseChildInfo(
            from: Data(#"{"nomeutilizador":"  ","nomeescola":""}"#.utf8)
        )
        #expect(info.userName == nil)
        #expect(info.schoolName == nil)
    }

    @Test("a malformed body yields no info instead of throwing")
    func toleratesMalformedInfo() throws {
        let info = GiaeClient.parseChildInfo(from: Data("not json".utf8))
        #expect(info.userName == nil)
    }

    @Test("the guid is the tail of the photo filename")
    func extractsGuidFromFileName() {
        #expect(
            GiaeClient.extractGuidutente(fromPhotoFileName: "foto_0EA4F2C1.jpg")
                == "0EA4F2C1"
        )
        // The directory prefix is dropped first, as Ruby's File.basename does.
        #expect(
            GiaeClient.extractGuidutente(fromPhotoFileName: "fotos/abc_0EA4F2C1-88B0.jpg")
                == "0EA4F2C1-88B0"
        )
        // Ruby's /_(.+)\./ finds no underscore, so there is no guid to use.
        #expect(GiaeClient.extractGuidutente(fromPhotoFileName: "9F1C-0EA4F2C1.jpg") == nil)
        #expect(GiaeClient.extractGuidutente(fromPhotoFileName: "nounderscore.jpg") == nil)
        #expect(GiaeClient.extractGuidutente(fromPhotoFileName: nil) == nil)
        #expect(GiaeClient.extractGuidutente(fromPhotoFileName: "  ") == nil)
    }

    @Test("a fotoutente is used as the path, and a guid is not")
    func picksTheRightPhotoURL() throws {
        let host = URL(string: "https://aemgn.giae.pt")!

        // `fetch_info` hands over a filename that is already a path. Using the
        // synthesised fotos_utentes pattern here 404s, which is why the photo
        // never appeared.
        let fromFileName = try GiaePhotoReference.fileName("fotos/abc_guid.jpg")
            .url(photoHost: host, username: "1234567890")
        #expect(fromFileName.absoluteString == "https://aemgn.giae.pt/fotos/abc_guid.jpg")

        // A guid from avaliacoesaluno has to be combined with the card number.
        let fromGuid = try GiaePhotoReference.guid("0EA4F2C1")
            .url(photoHost: host, username: "1234567890")
        #expect(
            fromGuid.absoluteString
                == "https://aemgn.giae.pt/temp_files/fotos_utentes/1234567890_0EA4F2C1.jpg"
        )

        // The two are genuinely different URLs, not variants of one.
        #expect(fromFileName != fromGuid)

        // A GIAE username can contain letters, and it goes straight into the
        // path, so it has to survive unchanged rather than get escaped.
        let lettered = try GiaePhotoReference.guid("0EA4F2C1")
            .url(photoHost: host, username: "aluno.abc123")
        #expect(
            lettered.absoluteString
                == "https://aemgn.giae.pt/temp_files/fotos_utentes/aluno.abc123_0EA4F2C1.jpg"
        )

        #expect(throws: GiaeError.self) {
            try GiaePhotoReference.fileName("  ").url(photoHost: host, username: "1")
        }
        #expect(throws: GiaeError.self) {
            try GiaePhotoReference.guid("").url(photoHost: host, username: "1")
        }
    }

    @Test("a refresh writes the name, school and photo")
    func refreshUpdatesProfile() async throws {
        let transport = MockTransport()
        await transport.enqueue(.init(status: 200, body: Data(), setCookie: ["token=abc"]))
        await transport.enqueue(.init(status: 200, body: try fixture("giae_refeicoes_tickets")))
        await transport.enqueue(.init(status: 200, body: try fixture("giae_refeicoes_ementas")))
        await transport.enqueue(.init(status: 200, body: Data(#"{"saldo":"14,31"}"#.utf8)))
        await transport.enqueue(.init(status: 200, body: try fixture("giae_child_info")))
        await transport.enqueue(.init(status: 200, body: Data([0xFF, 0xD8, 0xFF, 0xE0])))

        let childID = UUID()
        let store = InMemoryMealStore()
        let engine = SyncEngine(store: store) { GiaeClient(credentials: $0, transport: transport) }
        _ = try await engine.refresh(childID: childID, credentials: GiaeCredentials(username: "1", password: "2"))

        let profile = try #require(await store.profile(for: childID))
        #expect(profile.displayName == "Ana Silva")
        #expect(profile.schoolName == "Escola Basilio Delgado")
        #expect(profile.photoData == Data([0xFF, 0xD8, 0xFF, 0xE0]))
    }

    @Test("a failed profile fetch warns but keeps the meal data")
    func profileFailureIsNotFatal() async throws {
        let transport = MockTransport()
        await transport.enqueue(.init(status: 200, body: Data(), setCookie: ["token=abc"]))
        await transport.enqueue(.init(status: 200, body: try fixture("giae_refeicoes_tickets")))
        await transport.enqueue(.init(status: 200, body: try fixture("giae_refeicoes_ementas")))
        await transport.enqueue(.init(status: 200, body: Data(#"{"saldo":"14,31"}"#.utf8)))
        await transport.enqueue(.init(status: 500, body: Data()))

        let childID = UUID()
        let store = InMemoryMealStore()
        let engine = SyncEngine(store: store) { GiaeClient(credentials: $0, transport: transport) }
        let result = try await engine.refresh(childID: childID, credentials: GiaeCredentials(username: "1", password: "2"))

        #expect(result.outcome.ticketCount > 0)
        #expect(result.warnings.contains { $0.contains("name and school") })
        #expect(await store.profile(for: childID) == nil)
    }
}
