import XCTest
import AmalitKit

final class PortalURLTests: XCTestCase {
    private let config = AmalitClientConfig(
        baseURL: URL(string: "https://api.example")!,
        callbackScheme: "test",
        redirectURI: "test://callback",
        clientName: "Test",
        keychainService: "test",
        portalBaseURL: URL(string: "https://portal.example")!
    )

    /// Bare `/app` answers 404 on the portal, even for a signed-in user.
    func testPortalAppURLIsTheDashboard() {
        XCTAssertEqual(config.portalAppURL.absoluteString, "https://portal.example/app/dashboard")
    }

    func testPortalAccountURL() {
        XCTAssertEqual(config.portalAccountURL.absoluteString, "https://portal.example/app/account")
    }

    /// The account page shows the portal's host, not the API's.
    func testServerNameIsThePortalHost() {
        XCTAssertEqual(config.serverName, "portal.example")
    }
}
