import Foundation

/// The server environment this build talks to, chosen by the build flavor.
///
/// Values are set per build configuration in project.yml (AMALIT_* build
/// settings) and reach the app through Info.plist. Pick the flavor with the
/// scheme: "Amalit" (production) or "Amalit Staging".
struct AppEnvironment {
    /// "production" or "staging".
    let name: String
    /// API host: OAuth discovery, client registration, token and /graphql.
    let apiBaseURL: URL
    /// Web portal, for "Open in portal" links.
    let portalBaseURL: URL

    var isProduction: Bool { name == "production" }

    static let current = AppEnvironment(info: Bundle.main.infoDictionary ?? [:])

    init(info: [String: Any]) {
        name = Self.string("AmalitEnvironment", in: info)
        apiBaseURL = Self.httpsURL("AmalitAPIBaseURL", in: info)
        portalBaseURL = Self.httpsURL("AmalitPortalBaseURL", in: info)
    }

    // A missing or malformed value is a broken build configuration, not a
    // runtime condition: fail loudly at launch rather than silently talking
    // to the wrong server.
    private static func string(_ key: String, in info: [String: Any]) -> String {
        guard let value = info[key] as? String, !value.isEmpty, !value.hasPrefix("$(") else {
            fatalError("Info.plist \(key) is missing — check the build configuration in project.yml")
        }
        return value
    }

    private static func httpsURL(_ key: String, in info: [String: Any]) -> URL {
        let value = string(key, in: info)
        guard let url = URL(string: value), url.scheme == "https", url.host != nil else {
            fatalError("Info.plist \(key) is not an https URL: \(value)")
        }
        return url
    }
}
