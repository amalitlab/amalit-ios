import Foundation

/// One page of a server list.
public struct ListPage<Item> {
    public let items: [Item]
    /// Rows the server returned for this page. More than `items.count` when
    /// some rows could not be shown; the next page starts after all of them.
    public let rowCount: Int
    /// Size of the whole list, when the server says.
    public let total: Int?
    public let hasMore: Bool

    public init(items: [Item], rowCount: Int? = nil, total: Int? = nil, hasMore: Bool) {
        self.items = items
        self.rowCount = rowCount ?? items.count
        self.total = total
        self.hasMore = hasMore
    }
}

/// Hands out a list page by page. `next()` may throw; calling it again then
/// continues at the same place.
@MainActor
public protocol PageSource<Item>: AnyObject {
    associatedtype Item
    var total: Int? { get }
    var hasMore: Bool { get }
    func next() async throws -> [Item]
}

/// Walks one server list by offset.
@MainActor
public final class OffsetPager<Item>: PageSource {
    public private(set) var total: Int?
    public private(set) var hasMore = true
    private var offset = 0
    private let fetch: (_ offset: Int) async throws -> ListPage<Item>

    public init(fetch: @escaping (_ offset: Int) async throws -> ListPage<Item>) {
        self.fetch = fetch
    }

    public func next() async throws -> [Item] {
        guard hasMore else { return [] }
        let page = try await fetch(offset)
        offset += page.rowCount
        if let total = page.total { self.total = total }
        // An empty page ends the list whatever the server says, so a wrong
        // `hasMore` can never loop.
        hasMore = page.hasMore && page.rowCount > 0
        return page.items
    }
}

/// Merges two lists that are each already in order into one ordered list,
/// loading each side only as far as needed.
@MainActor
public final class MergedPager<Item>: PageSource {
    private final class Side {
        let pager: OffsetPager<Item>
        var buffer: [Item] = []
        init(_ pager: OffsetPager<Item>) { self.pager = pager }

        /// The next item is unknown until another page is loaded.
        @MainActor var needsPage: Bool { buffer.isEmpty && pager.hasMore }

        @MainActor func fill() async throws {
            while needsPage { buffer = try await pager.next() }
        }
    }

    private let left: Side
    private let right: Side
    private let rightComesFirst: (_ right: Item, _ left: Item) -> Bool

    /// `rightComesFirst` is a strict "less than"; on a tie the left item wins.
    public init(
        _ left: OffsetPager<Item>,
        _ right: OffsetPager<Item>,
        rightComesFirst: @escaping (_ right: Item, _ left: Item) -> Bool
    ) {
        self.left = Side(left)
        self.right = Side(right)
        self.rightComesFirst = rightComesFirst
    }

    public var total: Int? {
        guard let a = left.pager.total, let b = right.pager.total else { return nil }
        return a + b
    }

    public var hasMore: Bool {
        [left, right].contains { !$0.buffer.isEmpty || $0.pager.hasMore }
    }

    public func next() async throws -> [Item] {
        async let leftReady: Void = left.fill()
        async let rightReady: Void = right.fill()
        _ = try await (leftReady, rightReady)

        var merged: [Item] = []
        while !left.needsPage, !right.needsPage {
            if let r = right.buffer.first, left.buffer.first.map({ rightComesFirst(r, $0) }) ?? true {
                merged.append(right.buffer.removeFirst())
            } else if !left.buffer.isEmpty {
                merged.append(left.buffer.removeFirst())
            } else {
                break
            }
        }
        return merged
    }
}

/// A list on screen that grows page by page. Loading runs in the list's own
/// task, so a row that scrolls away never cancels it.
@MainActor
public final class PagedList<Item: Identifiable>: ObservableObject {
    @Published public private(set) var items: [Item] = []
    @Published public private(set) var hasMore = false
    @Published public private(set) var isLoading = false
    /// Why the last page failed. `loadMore()` clears it and tries again.
    @Published public private(set) var error: Error?
    /// Changes with every start and every loaded page: the identity of the
    /// loading row, so that a row still in view asks for the next page.
    @Published public private(set) var revision = 0
    /// Size of the whole list; nil while it is not known.
    @Published public private(set) var total: Int?

    /// Called for every failure that belongs to the current list.
    public var onError: ((Error) -> Void)?

    private var source: (any PageSource<Item>)?
    private var seen: Set<Item.ID> = []
    private var duplicates = 0
    private var isFirstPage = true
    private var task: Task<Void, Never>?

    public init() {}

    public var isStarted: Bool { source != nil }

    /// Nothing to show and nothing left to load.
    public var isEmpty: Bool { isStarted && items.isEmpty && !hasMore && error == nil }

    /// Begin a new list. With `keepingItems` the current items stay on screen
    /// until the first new page replaces them (pull to refresh).
    public func start(_ source: any PageSource<Item>, keepingItems: Bool = false) {
        abandon()
        self.source = source
        hasMore = true
        if !keepingItems {
            items = []
            total = nil
        }
    }

    /// Back to the unstarted state (sign-out, search cleared).
    public func reset() {
        abandon()
        items = []
        total = nil
    }

    /// Load the next page, or wait for the one already loading.
    public func loadMore() async {
        if let task { return await task.value }
        guard hasMore, let source else { return }
        error = nil
        isLoading = true
        let task = Task { await loadPage(from: source) }
        self.task = task
        await task.value
    }

    private func abandon() {
        task?.cancel()
        task = nil
        source = nil
        seen = []
        duplicates = 0
        isFirstPage = true
        isLoading = false
        hasMore = false
        error = nil
        revision += 1
    }

    private func loadPage(from source: any PageSource<Item>) async {
        var fresh: [Item] = []
        do {
            // Offset paging can repeat a row when the list changes between two
            // pages. A page of nothing but repeats would not grow the list.
            repeat {
                let page = try await source.next()
                guard source === self.source else { return }
                for item in page {
                    if seen.insert(item.id).inserted { fresh.append(item) } else { duplicates += 1 }
                }
            } while fresh.isEmpty && source.hasMore
            items = isFirstPage ? fresh : items + fresh
            isFirstPage = false
            hasMore = source.hasMore
            total = hasMore ? source.total.map { max($0 - duplicates, items.count) } : items.count
            finishLoading()
            revision += 1
        } catch {
            guard source === self.source else { return }
            self.error = error
            finishLoading()
            onError?(error)
        }
    }

    private func finishLoading() {
        task = nil
        isLoading = false
    }
}
