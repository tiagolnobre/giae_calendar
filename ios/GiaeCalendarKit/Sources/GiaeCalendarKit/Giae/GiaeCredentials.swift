import Foundation

/// Everything needed to talk to GIAE for one child, mirroring the fields the
/// Rails `children` table stores (encrypted there, in the Keychain here).
public struct GiaeCredentials: Sendable, Equatable, Hashable {
    public var username: String
    public var password: String
    public var schoolCode: String
    public var loginURL: URL

    /// GIAE does not publish a school list, so the app ships the default the
    /// Rails `Child::DEFAULT_SCHOOL_CODE` uses.
    public static let defaultSchoolCode = "161676"
    public static let defaultLoginURL = URL(string: "https://aemgn.giae.pt/index.html")!

    public init(
        username: String,
        password: String,
        schoolCode: String = GiaeCredentials.defaultSchoolCode,
        loginURL: URL = GiaeCredentials.defaultLoginURL
    ) {
        self.username = username
        self.password = password
        self.schoolCode = schoolCode.isEmpty ? Self.defaultSchoolCode : schoolCode
        self.loginURL = loginURL
    }

    /// Rails strips the last path segment: `.../index.html` -> `https://aemgn.giae.pt`.
    public var baseURL: URL {
        var components = URLComponents(url: loginURL, resolvingAgainstBaseURL: false)!
        var segments = components.path.split(separator: "/").map(String.init)
        segments.removeLast()
        // Ruby's sub leaves no trailing slash, and GIAE's Origin header
        // expects the bare host.
        components.path = segments.isEmpty ? "" : "/" + segments.joined(separator: "/")
        return components.url!
    }
}
