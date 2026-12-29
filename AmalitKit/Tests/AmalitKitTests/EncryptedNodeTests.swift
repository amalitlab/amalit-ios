import XCTest
@testable import AmalitKit

/// Nodes in an encrypted memory (issue #10): the server returns `content` and
/// `abstract` as ciphertext, so the client must learn the encryption state
/// first and never request those fields.
final class EncryptedNodeTests: XCTestCase {
    private let client = AmalitClient(
        config: AmalitClientConfig(
            baseURL: URL(string: "https://api.test")!,
            callbackScheme: "test", redirectURI: "test://cb",
            clientName: "Test", keychainService: "test",
            portalBaseURL: URL(string: "https://portal.test")!
        ),
        token: "token"
    )

    override func tearDown() {
        StubServer.stop()
        super.tearDown()
    }

    // MARK: Query selection

    func testEncryptedNodeNeverRequestsProtectedFields() async throws {
        serveNode(encrypted: true)
        // Only a ref, as on direct entry: no list result to learn the state from.
        let node = try await client.node(ref: "n1")

        XCTAssertFalse(StubServer.requests.isEmpty)
        for request in StubServer.requests {
            XCTAssertFalse(requestsProtectedFields(request.query), request.query)
        }
        XCTAssertNil(node?.content)
        XCTAssertNil(node?.abstract)
        XCTAssertEqual(node?.name, "Node")
        XCTAssertEqual(node?.tags, ["a"])
    }

    func testEncryptionStateIsRequestedBeforeProtectedFields() async throws {
        serveNode(encrypted: false)
        let node = try await client.node(ref: "n1")

        let first = try XCTUnwrap(StubServer.requests.first)
        XCTAssertTrue(first.query.contains("isEncrypted"))
        XCTAssertFalse(requestsProtectedFields(first.query))
        XCTAssertEqual(node?.content, "Body")
        XCTAssertEqual(node?.abstract, "Summary")
    }

    @MainActor
    func testMemoryAndNodeListsRequestEncryptionState() async throws {
        StubServer.start { request in
            request.query.contains("memories(")
                ? #"{"data":{"memories":{"total":0,"items":[]}}}"#
                : #"{"data":{"findNodes":{"hits":[]}}}"#
        }
        _ = try await client.memories().next()
        _ = try await client.nodes(inMemory: "m1").next()
        _ = try await client.nodes(matching: "word").next()

        XCTAssertEqual(StubServer.requests.count, 4)
        for request in StubServer.requests {
            XCTAssertTrue(request.query.contains("isEncrypted"), request.query)
            XCTAssertFalse(requestsProtectedFields(request.query), request.query)
        }
    }

    // MARK: Presentation

    func testEncryptedNodeLinksToTheServersPortalUrl() async throws {
        serveNode(encrypted: true, portalUrl: "https://portal.test/from-server")
        let node = try await client.node(ref: "n1")
        XCTAssertEqual(node?.body, .encrypted(portalURL: URL(string: "https://portal.test/from-server")))
    }

    func testEncryptedNodeWithoutPortalUrlHasNoLink() async throws {
        serveNode(encrypted: true, portalUrl: nil)
        let node = try await client.node(ref: "n1")
        XCTAssertEqual(node?.body, .encrypted(portalURL: nil))
    }

    func testUnencryptedNodeShowsContentThenAbstractThenNothing() async throws {
        serveNode(encrypted: false)
        var node = try await client.node(ref: "n1")
        XCTAssertEqual(node?.body, .content("Body"))
        node?.content = ""
        XCTAssertEqual(node?.body, .abstract("Summary"))
        node?.abstract = nil
        XCTAssertEqual(node?.body, .empty)
    }

    /// The prefix is not a contract: plaintext that looks like it still shows.
    func testCiphertextLookalikeInUnencryptedMemoryIsShown() async throws {
        serveNode(encrypted: false)
        var node = try await client.node(ref: "n1")
        node?.content = "enc:v1: is our prefix"
        XCTAssertEqual(node?.body, .content("enc:v1: is our prefix"))
    }

    func testMemoryEncryptedBetweenRequestsDropsCiphertext() async throws {
        StubServer.start { request in
            self.requestsProtectedFields(request.query)
                ? self.nodeJSON(encrypted: true, protected: true)
                : self.nodeJSON(encrypted: false, protected: false)
        }
        let node = try await client.node(ref: "n1")
        XCTAssertEqual(StubServer.requests.count, 2)
        XCTAssertNil(node?.content)
        XCTAssertNil(node?.abstract)
        XCTAssertEqual(node?.body, .encrypted(portalURL: URL(string: "https://portal.test/n1")))
    }

    func testUnknownEncryptionStateRequestsNothingProtected() async throws {
        StubServer.start { _ in self.nodeJSON(encrypted: nil, protected: false) }
        let node = try await client.node(ref: "n1")
        XCTAssertEqual(StubServer.requests.count, 1)
        XCTAssertEqual(node?.body, .encryptionUnknown)
    }

    func testMissingNodeIsNil() async throws {
        StubServer.start { _ in #"{"data":{"node":null}}"# }
        let node = try await client.node(ref: "n1")
        XCTAssertNil(node)
    }

    // MARK: Helpers

    private func requestsProtectedFields(_ query: String) -> Bool {
        query.range(of: #"\b(content|abstract|data)\b"#, options: .regularExpression) != nil
    }

    /// Behaves like the server: an encrypted memory's protected fields come
    /// back as ciphertext when asked for.
    private func serveNode(encrypted: Bool, portalUrl: String? = "https://portal.test/n1") {
        StubServer.start { request in
            self.nodeJSON(
                encrypted: encrypted,
                protected: self.requestsProtectedFields(request.query),
                portalUrl: portalUrl
            )
        }
    }

    /// `encrypted: nil` is a node whose memory the server left out.
    private func nodeJSON(
        encrypted: Bool?, protected: Bool, portalUrl: String? = "https://portal.test/n1"
    ) -> String {
        var node: [String: Any] = [
            "id": "n1", "loc": "a:b", "name": "Node", "description": "About",
            "nodeType": "info", "tags": ["a"], "updatedAt": "2026-12-26T00:00:00Z",
            "urn": "hrn:node:x:m:a:b", "portalUrl": portalUrl ?? NSNull(),
        ]
        if let encrypted {
            node["memory"] = ["urn": "hrn:mem:x:m", "name": "Memory", "isEncrypted": encrypted]
        }
        if protected {
            node["content"] = encrypted == true ? "enc:v1:AAAA" : "Body"
            node["abstract"] = encrypted == true ? "enc:v1:BBBB" : "Summary"
        }
        let data = try! JSONSerialization.data(withJSONObject: ["data": ["node": node]])
        return String(decoding: data, as: UTF8.self)
    }
}
