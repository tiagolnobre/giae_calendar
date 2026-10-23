import Foundation
import Security

/// Where the GIAE card number and PIN live.
///
/// The Rails app uses Active Record `encrypts`; on iOS the equivalent is the
/// Keychain, which keeps the PIN out of the SwiftData store file and out of
/// iCloud backups (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
public protocol CredentialStore: Sendable {
    func save(_ credentials: GiaeCredentials, for id: UUID) async throws
    func load(for id: UUID) async throws -> GiaeCredentials?
    func delete(for id: UUID) async throws
}

public struct KeychainCredentialStore: CredentialStore {
    private let service: String

    public init(service: String = "pt.tiago.giae-calendar.giae") {
        self.service = service
    }

    public func save(_ credentials: GiaeCredentials, for id: UUID) async throws {
        let data = try JSONEncoder().encode(StoredCredentials(credentials))
        // SecItemAdd fails with errSecDuplicateItem, so replace instead.
        try await delete(for: id)

        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data,
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.status(status)
        }
    }

    public func load(for id: UUID) async throws -> GiaeCredentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { return nil }
            return try JSONDecoder().decode(StoredCredentials.self, from: data).credentials
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.status(status)
        }
    }

    public func delete(for id: UUID) async throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.status(status)
        }
    }

    private struct StoredCredentials: Codable {
        let username: String
        let password: String
        let schoolCode: String
        let loginURLString: String

        init(_ credentials: GiaeCredentials) {
            username = credentials.username
            password = credentials.password
            schoolCode = credentials.schoolCode
            loginURLString = credentials.loginURL.absoluteString
        }

        var credentials: GiaeCredentials {
            GiaeCredentials(
                username: username,
                password: password,
                schoolCode: schoolCode,
                loginURL: URL(string: loginURLString) ?? GiaeCredentials.defaultLoginURL
            )
        }
    }
}

public enum KeychainError: Error, Equatable {
    case status(OSStatus)

    /// `-34018`, returned when the app carries no `application-identifier`.
    public static let missingEntitlement: KeychainError = .status(-34_018)

    public var userMessage: String {
        switch self {
        case .status(let status):
            if status == -34_018 {
                return "This build has no keychain entitlement, so the card number and PIN cannot be stored. Rebuild the app with code signing enabled."
            }
            return "Could not access the keychain (status \(status))."
        }
    }
}

extension KeychainError: LocalizedError {
    public var errorDescription: String? { userMessage }
}

/// In-memory stand-in for previews and tests.
public actor InMemoryCredentialStore: CredentialStore {
    private var credentials: [UUID: GiaeCredentials] = [:]

    public init() {}

    /// Seeds credentials, mirroring `InMemoryChildDirectory(children:)`.
    public init(values: [UUID: GiaeCredentials]) {
        credentials = values
    }

    public func save(_ credentials: GiaeCredentials, for id: UUID) async throws {
        self.credentials[id] = credentials
    }

    public func load(for id: UUID) async throws -> GiaeCredentials? {
        credentials[id]
    }

    public func delete(for id: UUID) async throws {
        credentials[id] = nil
    }
}
