import XCTest
import AmalitKit

final class PortalURLTests: XCTestCase {
    /// Bare `/app` answers 404 on the portal, even for a signed-in user.
    func testPortalAppURLIsTheDashboard() {
        let config = AmalitClientConfig(
            callbackScheme: "test",
            redirectURI: "test://callback",
            clientName: "Test",
            keychainService: "test",
            portalBaseURL: URL(string: "https://portal.example")!
        )
        XCTAssertEqual(config.portalAppURL.absoluteString, "https://portal.example/app/dashboard")
    }
}
