import Foundation

/// The failure modes `GiaeScraperService` distinguishes. The UI maps each one
/// to a different message, so they stay separate instead of collapsing into a
/// generic "network error".
public enum GiaeError: Error, Sendable, Equatable {
    /// Wrong card number or PIN. Only raised for the login call itself.
    case loginFailed(String)
    /// The stored GIAE session stopped working mid-flight (HTTP 401 or a body
    /// that says so). The client clears its cookie and logs in again.
    case sessionExpired(String)
    case accessDenied(String)
    case transport(String)
    case unexpectedStatus(code: Int, body: String)
    case decoding(String)

    public var isRetryable: Bool {
        switch self {
        case .sessionExpired, .transport, .unexpectedStatus: return true
        case .loginFailed, .accessDenied, .decoding: return false
        }
    }

    public var userMessage: String {
        switch self {
        case .loginFailed:
            return "GIAE rejected the card number or PIN for this child."
        case .sessionExpired:
            return "The GIAE session expired. Refreshing signs in again."
        case .accessDenied:
            return "GIAE refused the request. Try again later."
        case .transport:
            return "Could not reach GIAE. Check the connection and try again."
        case .unexpectedStatus(let code, _):
            return "GIAE returned an unexpected response (HTTP \(code))."
        case .decoding:
            return "GIAE sent a response this app could not read."
        }
    }
}

extension GiaeError: LocalizedError {
    public var errorDescription: String? { userMessage }
}
