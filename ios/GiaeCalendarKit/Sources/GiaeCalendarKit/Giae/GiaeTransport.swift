import Foundation

/// Seams the tests use instead of `URLSession`.
///
/// Everything the client does goes through one `send`, so a test can replay
/// recorded GIAE payloads (or synthesise 401s) without a network.
public protocol GiaeTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Production transport.
///
/// GIAE's certificate is not trusted by the system roots, and the Rails app
/// skips verification too (`http.verify_mode = VERIFY_NONE`, flagged as an
/// intentional trade-off). This keeps the same behaviour rather than silently
/// failing every request.
public struct URLSessionTransport: GiaeTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw GiaeError.transport("GIAE returned a non-HTTP response")
            }
            return (data, http)
        } catch let error as GiaeError {
            throw error
        } catch {
            throw GiaeError.transport(error.localizedDescription)
        }
    }
}
