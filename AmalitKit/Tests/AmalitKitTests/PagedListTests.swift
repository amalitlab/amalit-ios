import XCTest
@testable import AmalitKit

@MainActor
final class PagedListTests: XCTestCase {
    private struct Row: Identifiable, Equatable { let id: Int }
    private struct Offline: Error {}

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

    /// Pages through `rows`, `size` at a time.
    private func pager(_ rows: [Int], size: Int, onFetch: @escaping (Int) throws -> Void = { _ in }) -> OffsetPager<Row> {
        OffsetPager { offset in
            try onFetch(offset)
            let page = rows.dropFirst(offset).prefix(size).map(Row.init)
            return ListPage(items: page, total: rows.count, hasMore: offset + page.count < rows.count)
        }
    }

    // MARK: PagedList

    func testLoadsOnePageAtATimeUntilComplete() async {
        var offsets: [Int] = []
        let list = PagedList<Row>()
        list.start(pager(Array(0..<5), size: 2) { offsets.append($0) })

        await list.loadMore()
        XCTAssertEqual(list.items.map(\.id), [0, 1])
        XCTAssertEqual(list.total, 5)
        XCTAssertTrue(list.hasMore)

        await list.loadMore()
        await list.loadMore()
        XCTAssertEqual(list.items.map(\.id), [0, 1, 2, 3, 4])
        XCTAssertFalse(list.hasMore)

        await list.loadMore()
        XCTAssertEqual(offsets, [0, 2, 4])
    }

    func testConcurrentCallsLoadOnePage() async {
        var fetches = 0
        let list = PagedList<Row>()
        list.start(pager(Array(0..<9), size: 3) { _ in fetches += 1 })
        async let first: Void = list.loadMore()
        async let second: Void = list.loadMore()
        _ = await (first, second)
        XCTAssertEqual(fetches, 1)
        XCTAssertEqual(list.items.count, 3)
    }

    func testFailedPageKeepsItemsAndRetriesTheSamePage() async {
        var offline = false
        var offsets: [Int] = []
        var reported = 0
        let list = PagedList<Row>()
        list.onError = { _ in reported += 1 }
        list.start(pager(Array(0..<4), size: 2) {
            offsets.append($0)
            if offline { throw Offline() }
        })
        await list.loadMore()
        offline = true
        await list.loadMore()
        XCTAssertNotNil(list.error)
        XCTAssertEqual(reported, 1)
        XCTAssertEqual(list.items.count, 2)
        XCTAssertFalse(list.isEmpty)

        offline = false
        await list.loadMore()
        XCTAssertNil(list.error)
        XCTAssertEqual(list.items.map(\.id), [0, 1, 2, 3])
        XCTAssertEqual(offsets, [0, 2, 2])
    }

    func testRepeatedRowsAreShownOnceAndAPageOfRepeatsLoadsTheNext() async {
        let list = PagedList<Row>()
        list.start(pager([1, 2, 1, 2, 3], size: 2))
        await list.loadMore()
        await list.loadMore()
        XCTAssertEqual(list.items.map(\.id), [1, 2, 3])
        XCTAssertEqual(list.total, 3)
        XCTAssertFalse(list.hasMore)
    }

    func testAPageThatArrivesAfterANewStartIsDropped() async {
        let list = PagedList<Row>()
        var release: CheckedContinuation<Void, Never>?
        list.start(OffsetPager { _ in
            await withCheckedContinuation { release = $0 }
            return ListPage(items: [Row(id: 99)], hasMore: false)
        })
        let stale = Task { await list.loadMore() }
        while release == nil { await Task.yield() }

        list.start(pager([1], size: 1))
        await list.loadMore()
        release?.resume()
        await stale.value
        XCTAssertEqual(list.items.map(\.id), [1])
        XCTAssertFalse(list.isLoading)
    }

    func testRefreshKeepsItemsUntilTheNewPageArrives() async {
        let list = PagedList<Row>()
        list.start(pager([1, 2, 3], size: 2))
        await list.loadMore()
        list.start(pager([4, 5], size: 2), keepingItems: true)
        XCTAssertEqual(list.items.map(\.id), [1, 2])
        await list.loadMore()
        XCTAssertEqual(list.items.map(\.id), [4, 5])
    }

    // MARK: Merging

    func testMergedListsStayInOrderAcrossPages() async throws {
        let left = [1, 4, 5, 6, 7, 20], right = [2, 3, 8, 30, 31]
        let merged = MergedPager(pager(left, size: 2), pager(right, size: 2)) { $0.id < $1.id }
        var ids: [Int] = []
        while merged.hasMore { ids += try await merged.next().map(\.id) }
        XCTAssertEqual(ids, (left + right).sorted())
        XCTAssertEqual(merged.total, 11)
    }

    func testMergeSurvivesAFailureOnOneSide() async throws {
        var offline = true
        let merged = MergedPager(
            pager([1, 3], size: 2),
            pager([2, 4], size: 2) { _ in if offline { throw Offline() } }
        ) { $0.id < $1.id }
        do {
            _ = try await merged.next()
            XCTFail("expected the failure")
        } catch {}
        offline = false
        var ids: [Int] = []
        while merged.hasMore { ids += try await merged.next().map(\.id) }
        XCTAssertEqual(ids, [1, 2, 3, 4])
    }

    // MARK: Requests

    func testMemoriesMergeOwnAndSharedAndSendOffsets() async throws {
        let size = AmalitClient.pageSize
        StubServer.start { request in
            let shared = request.variables["filter"] != nil
            let offset = request.variables["offset"] as? Int ?? 0
            let rows = shared ? ["Memory 0000b"] : (0..<(size + 1)).map { String(format: "Memory %04d", $0) }
            let page = rows.dropFirst(offset).prefix(size).map(Self.memory(named:))
            return "{\"data\":{\"memories\":{\"total\":\(rows.count),\"items\":[\(page.joined(separator: ","))]}}}"
        }
        let list = PagedList<Memory>()
        list.start(client.memories())
        await list.loadMore()
        XCTAssertEqual(list.items.prefix(3).map(\.name), ["Memory 0000", "Memory 0000b", "Memory 0001"])
        XCTAssertEqual(list.items.filter(\.isShared).map(\.name), ["Memory 0000b"])
        XCTAssertEqual(list.total, size + 2)

        await list.loadMore()
        XCTAssertEqual(list.items.count, size + 2)
        XCTAssertFalse(list.hasMore)
        // Null is not the same as absent to the server.
        XCTAssertEqual(StubServer.requests.filter { $0.variables["filter"] == nil }.compactMap { $0.variables["offset"] as? Int }, [0, size])
    }

    func testMemoriesByNameKeepTheServersOrderAndSkipUnreadableOnes() async throws {
        StubServer.start { request in
            if request.query.contains("globalSearch") {
                return #"{"data":{"globalSearch":{"total":3,"hits":[{"id":"exact"},{"id":"gone"},{"id":"prefix"}]}}}"#
            }
            let exact = Self.memory(named: "exact").dropLast() + #","myShare":null}"#
            let prefix = Self.memory(named: "prefix").dropLast() + #","myShare":{"role":"READER"}}"#
            return "{\"data\":{\"m2\":\(prefix),\"m1\":null,\"m0\":\(exact)}}"
        }
        let source = client.memories(named: "say \"hi\" (now)")
        let found = try await source.next()
        XCTAssertEqual(found.map(\.name), ["exact", "prefix"])
        XCTAssertEqual(found.map(\.isShared), [false, true])
        XCTAssertFalse(source.hasMore)
        XCTAssertEqual(StubServer.requests.first?.variables["query"] as? String, "say \"hi\" (now)")
        XCTAssertEqual(StubServer.requests.last?.variables["m1"] as? String, "gone")
    }

    func testNoMatchingMemoriesNeedsOneRequest() async throws {
        StubServer.start { _ in #"{"data":{"globalSearch":{"total":0,"hits":[]}}}"# }
        let source = client.memories(named: "nothing")
        let found = try await source.next()
        XCTAssertTrue(found.isEmpty)
        XCTAssertFalse(source.hasMore)
        XCTAssertEqual(StubServer.requests.count, 1)
    }

    func testNodeListsFollowHasMore() async throws {
        StubServer.start { request in
            let offset = request.variables["offset"] as? Int ?? 0
            let node = "{\"id\":\"n\(offset)\",\"loc\":\"a\",\"name\":\"N\",\"nodeType\":\"info\"}"
            return "{\"data\":{\"findNodes\":{\"hasMore\":\(offset < 2),\"hits\":[{\"node\":\(node)}]}}}"
        }
        for source in [client.nodes(inMemory: "m"), client.nodes(matching: "word")] {
            let list = PagedList<AmalitNode>()
            list.start(source)
            while list.hasMore { await list.loadMore() }
            XCTAssertEqual(list.items.map(\.id), ["n0", "n1", "n2"])
        }
    }

    private static func memory(named name: String) -> String {
        "{\"id\":\"\(name)\",\"urn\":\"o:\(name)\",\"name\":\"\(name)\",\"shortDescription\":null,\"class\":\"knowledge\",\"isEncrypted\":false}"
    }
}
