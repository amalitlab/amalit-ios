import Foundation

/// Errors surfaced to the UI. `unauthorized` means the token was rejected and
/// the app should drop back to the signed-out state (there is no refresh in v1).
public enum AmalitError: LocalizedError {
    case notAuthenticated
    case unauthorized
    /// The server rejected the request as malformed (GraphQL BAD_USER_INPUT),
    /// e.g. findNodes' boolean-query parser on unbalanced syntax. Split out
    /// from `.graphQL` so callers can retry with sanitized input.
    case badUserInput(String)
    case transport(String)
    case graphQL(String)

    public var errorDescription: String? {
        switch self {
        case .notAuthenticated: return "Not signed in."
        case .unauthorized: return "Your session expired. Please sign in again."
        case .badUserInput(let m): return m
        case .transport(let m): return m
        case .graphQL(let m): return m
        }
    }
}

/// Thin GraphQL client for the Amalit API. Stateless apart from the config and
/// bearer token it is constructed with.
public struct AmalitClient {
    public let config: AmalitClientConfig
    public let token: String

    public init(config: AmalitClientConfig, token: String) {
        self.config = config
        self.token = token
    }

    // MARK: Typed operations

    public func me() async throws -> MeUser? {
        struct Payload: Decodable { let me: MeUser? }
        let query = "query { me { id name email handle avatarUrl } }"
        return try await run(query, Payload.self).me
    }

    // MARK: Lists (all paged)

    public static let pageSize = 50
    /// Memories matching a search sit above the nodes, so they come in small
    /// pages that leave the nodes in reach.
    public static let memoryMatchPageSize = 10

    /// Every memory the user can read, in name order: the default surface
    /// merged with the memories other users shared with them. The server keeps
    /// those behind the explicit `sharedWithMe` filter, so they are two lists.
    @MainActor
    public func memories() -> any PageSource<Memory> {
        MergedPager(
            OffsetPager { try await memoriesPage(sharedWithMe: false, offset: $0) },
            OffsetPager { try await memoriesPage(sharedWithMe: true, offset: $0) },
            rightComesFirst: { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        )
    }

    /// Memories whose name contains `name`: exact matches first, then names
    /// starting with it, then the rest.
    @MainActor
    public func memories(named name: String) -> any PageSource<Memory> {
        OffsetPager { try await memoryMatchesPage(name: name, offset: $0) }
    }

    /// One memory's nodes in loc order, so the tree order is stable.
    @MainActor
    public func nodes(inMemory memoryId: String) -> any PageSource<AmalitNode> {
        OffsetPager { try await memoryNodesPage(memoryId: memoryId, offset: $0) }
    }

    /// Nodes whose text matches `search`, best match first.
    @MainActor
    public func nodes(matching search: String) -> any PageSource<AmalitNode> {
        OffsetPager { try await matchingNodesPage(search: search, offset: $0) }
    }

    private static let memoryFields = "id urn name shortDescription class isEncrypted"

    private func memoriesPage(sharedWithMe: Bool, offset: Int) async throws -> ListPage<Memory> {
        struct Payload: Decodable { let memories: Page<Memory> }
        let query = """
        query($filter: MemoryFilter, $limit: Int, $offset: Int) {
          memories(filter: $filter, limit: $limit, offset: $offset) {
            total
            items { \(Self.memoryFields) }
          }
        }
        """
        var variables: [String: Any] = ["limit": Self.pageSize, "offset": offset]
        // Omitted (not null/false) when unset — the default surface.
        if sharedWithMe { variables["filter"] = ["sharedWithMe": true] }
        let page = try await run(query, Payload.self, variables: variables).memories
        let items = page.items.map { memory in
            var memory = memory
            memory.isShared = sharedWithMe
            return memory
        }
        return ListPage(items: items, total: page.total, hasMore: offset + items.count < page.total)
    }

    private func memoryMatchesPage(name: String, offset: Int) async throws -> ListPage<Memory> {
        struct Hit: Decodable { let id: String }
        struct Result: Decodable { let hits: [Hit]; let total: Int }
        struct Payload: Decodable { let globalSearch: Result }
        // `memories` has no name filter; globalSearch has, and ranks. It takes
        // the text literally (no boolean grammar). Name only: the default also
        // matches URNs, where one organization name matches all its memories.
        let query = """
        query($query: String!, $limit: Int, $offset: Int) {
          globalSearch(query: $query, entityTypes: [memory], fields: [name], limit: $limit, offset: $offset) {
            total
            hits { id }
          }
        }
        """
        let variables: [String: Any] = [
            "query": name, "limit": Self.memoryMatchPageSize, "offset": offset,
        ]
        let result = try await run(query, Payload.self, variables: variables).globalSearch
        return ListPage(
            items: try await memories(ids: result.hits.map(\.id)),
            rowCount: result.hits.count,
            total: result.total,
            hasMore: offset + result.hits.count < result.total
        )
    }

    /// The memories with these ids, in this order, in one request. A hit
    /// carries neither the class nor the encryption state, so they are read
    /// here. A memory that is gone or no longer readable is left out.
    private func memories(ids: [String]) async throws -> [Memory] {
        guard !ids.isEmpty else { return [] }
        struct Match: Decodable {
            struct Share: Decodable { let role: String }
            let memory: Memory
            private enum CodingKeys: String, CodingKey { case myShare }
            init(from decoder: Decoder) throws {
                var memory = try Memory(from: decoder)
                let container = try decoder.container(keyedBy: CodingKeys.self)
                memory.isShared = try container.decodeIfPresent(Share.self, forKey: .myShare) != nil
                self.memory = memory
            }
        }
        let parameters = ids.indices.map { "$m\($0): ID!" }.joined(separator: ", ")
        let selections = ids.indices
            .map { "m\($0): memory(ref: $m\($0)) { \(Self.memoryFields) myShare { role } }" }
            .joined(separator: "\n")
        let variables = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ("m\($0)", $1) })
        let found = try await run(
            "query(\(parameters)) {\n\(selections)\n}", [String: Match?].self, variables: variables
        )
        return ids.indices.compactMap { (found["m\($0)"] ?? nil)?.memory }
    }

    public func taskNodes(memoryId: String? = nil, limit: Int = 200) async throws -> [AmalitNode] {
        struct Payload: Decodable { let findNodes: FindNodesResult }
        // Query omitted → findNodes returns a deterministic filtered list
        // (subsumes the old `nodes` query). Scope is a structured NodeFilter:
        // runnable-only, optionally narrowed to one memory.
        let query = """
        query($filter: NodeFilter, $limit: Int) {
          findNodes(filter: $filter, limit: $limit) {
            hits { node { \(Self.nodeFields) } }
          }
        }
        """
        var filter: [String: Any] = ["isRunnable": true]
        if let memoryId { filter["memoryRefs"] = [memoryId] }
        let variables: [String: Any] = ["filter": filter, "limit": limit]
        return try await run(query, Payload.self, variables: variables).findNodes.nodes
    }

    private func memoryNodesPage(memoryId: String, offset: Int) async throws -> ListPage<AmalitNode> {
        struct Payload: Decodable { let findNodes: FindNodesResult }
        let query = """
        query($filter: NodeFilter, $limit: Int, $offset: Int) {
          findNodes(filter: $filter, sort: loc, limit: $limit, offset: $offset) {
            hasMore
            hits { node { \(Self.nodeFields) } }
          }
        }
        """
        let variables: [String: Any] = [
            "filter": ["memoryRefs": [memoryId]],
            "limit": Self.pageSize,
            "offset": offset,
        ]
        return try await run(query, Payload.self, variables: variables).findNodes.page
    }

    /// Fetch one node's full detail. `ref` accepts a node PK or a
    /// fully-qualified URN; denied and missing both come back nil (the server
    /// deliberately doesn't distinguish them on this surface).
    ///
    /// Two requests on purpose: in an encrypted memory `content` and
    /// `abstract` are ciphertext, so the encryption state is read first and
    /// those fields are requested only when the memory is not encrypted.
    public func node(ref: String) async throws -> AmalitNodeDetail? {
        struct Payload: Decodable { let node: AmalitNodeDetail? }
        let query = """
        query($ref: ID!) {
          node(ref: $ref) {
            id loc name description nodeType tags updatedAt urn portalUrl
            memory { urn name isEncrypted }
          }
        }
        """
        guard var node = try await run(query, Payload.self, variables: ["ref": ref]).node else {
            return nil
        }
        guard node.memory?.isEncrypted == false else { return node }

        struct ProtectedFields: Decodable {
            let abstract: String?
            let content: String?
            let memory: AmalitNode.NodeMemory?
        }
        struct ProtectedPayload: Decodable { let node: ProtectedFields? }
        let protectedQuery = """
        query($ref: ID!) {
          node(ref: $ref) { abstract content memory { urn name isEncrypted } }
        }
        """
        guard let fields = try await run(
            protectedQuery, ProtectedPayload.self, variables: ["ref": ref]
        ).node else { return nil }
        // The memory may have been encrypted between the two requests: the
        // newer state wins, and ciphertext is dropped.
        node.memory = fields.memory
        guard fields.memory?.isEncrypted == false else { return node }
        node.abstract = fields.abstract
        node.content = fields.content
        return node
    }

    private func matchingNodesPage(search: String, offset: Int) async throws -> ListPage<AmalitNode> {
        // The search box is free-form text, but findNodes' keyword mode
        // parses a boolean query grammar — send a literal-safe form so no
        // user input is rejected as malformed syntax.
        let safe = Self.literalSafeQuery(search)
        do {
            return try await keywordSearch(safe, offset: offset)
        } catch AmalitError.badUserInput(let message) {
            // Defensive backstop: if the sanitizer missed a parser edge case,
            // retry once with the whole input as a quoted phrase (the
            // grammar's literal form) so user input never surfaces as an
            // error dialog.
            let quoted = Self.quotedPhrase(search)
            guard quoted != safe else { throw AmalitError.badUserInput(message) }
            return try await keywordSearch(quoted, offset: offset)
        }
    }

    private func keywordSearch(_ search: String, offset: Int) async throws -> ListPage<AmalitNode> {
        struct Payload: Decodable { let findNodes: FindNodesResult }
        // mode:keyword keeps the old substring-search intent (now stemmed,
        // relevance-ranked Postgres FTS) without pulling in the vector index.
        let query = """
        query($query: String, $limit: Int, $offset: Int) {
          findNodes(query: $query, mode: keyword, limit: $limit, offset: $offset) {
            hasMore
            hits { node { \(Self.nodeFields) } }
          }
        }
        """
        let variables: [String: Any] = ["query": search, "limit": Self.pageSize, "offset": offset]
        return try await run(query, Payload.self, variables: variables).findNodes.page
    }

    // MARK: Boolean-query sanitizing

    /// findNodes' keyword mode parses a boolean grammar (amalit-server
    /// src/lib/retrieval/tsquery.ts): parentheses group, double quotes
    /// delimit phrases, bare AND / OR / NOT words are operators (matched
    /// case-insensitively), and a leading `-` negates. Malformed input —
    /// an unmatched parenthesis or quote, a dangling operator — is rejected
    /// with BAD_USER_INPUT. The old `nodes(search:)` did literal substring
    /// matching, so when free-form input contains any of that syntax, send
    /// the whole thing as one quoted phrase instead — the parser's literal
    /// form, closest to the old semantics. Plain input passes through
    /// unchanged (implicit AND of stemmed terms).
    public static func literalSafeQuery(_ raw: String) -> String {
        hasBooleanSyntax(raw) ? quotedPhrase(raw) : raw
    }

    private static func hasBooleanSyntax(_ s: String) -> Bool {
        if s.contains("(") || s.contains(")") || s.contains("\"") { return true }
        // The server tokenizer splits bare runs on whitespace (parens/quotes
        // are handled above) and uppercases words before operator matching.
        return s.split(whereSeparator: \.isWhitespace).contains { word in
            let upper = word.uppercased()
            if upper == "AND" || upper == "OR" || upper == "NOT" { return true }
            return word.count > 1 && word.first == "-"
        }
    }

    /// Wrap the input in double quotes, dropping embedded quotes (replaced
    /// with spaces — the grammar has no escape sequence for them).
    private static func quotedPhrase(_ raw: String) -> String {
        "\"" + raw.replacingOccurrences(of: "\"", with: " ") + "\""
    }

    private static let nodeFields = """
    id loc name description nodeType urn memory { urn name isEncrypted }
    """

    /// findNodes envelope: a scored-hit list. The app only needs the nodes, so
    /// `nodes` flattens `hits[].node` back to the `[AmalitNode]` the callers use.
    private struct FindNodesResult: Decodable {
        struct Hit: Decodable { let node: AmalitNode }
        let hits: [Hit]
        let hasMore: Bool?
        var nodes: [AmalitNode] { hits.map(\.node) }
        /// Without the server's word (null for some searches), a full page
        /// means there may be more. This surface never reports a total.
        var page: ListPage<AmalitNode> {
            ListPage(items: nodes, hasMore: hasMore ?? (hits.count >= AmalitClient.pageSize))
        }
    }

    /// Uniform { items, total } page envelope shared by every find-many query
    /// on the #473 read surface (memories, apps, organizations, users, …).
    private struct Page<Item: Decodable>: Decodable {
        let items: [Item]
        let total: Int
    }

    // MARK: Transport

    private func run<T: Decodable>(
        _ query: String,
        _ type: T.Type,
        variables: [String: Any] = [:]
    ) async throws -> T {
        var request = URLRequest(url: config.graphQLURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        var body: [String: Any] = ["query": query]
        // Drop nil values — NSNull or a Swift Optional.none wrapped in Any — so
        // ID-typed optionals serialize as absent rather than null.
        let cleaned = variables.filter { _, value in
            if value is NSNull { return false }
            let mirror = Mirror(reflecting: value)
            if mirror.displayStyle == .optional { return !mirror.children.isEmpty }
            return true
        }
        if !cleaned.isEmpty { body["variables"] = cleaned }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw AmalitError.transport(error.localizedDescription)
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 {
            throw AmalitError.unauthorized
        }
        guard (200..<300).contains(status) else {
            throw AmalitError.transport("HTTP \(status)")
        }

        let decoded: GraphQLResponse<T>
        do {
            decoded = try JSONDecoder().decode(GraphQLResponse<T>.self, from: data)
        } catch {
            throw AmalitError.graphQL("Couldn't parse the server response.")
        }
        if let errors = decoded.errors, !errors.isEmpty {
            let message = errors.map(\.message).joined(separator: "; ")
            if message.lowercased().contains("unauth") || message.lowercased().contains("forbidden") {
                throw AmalitError.unauthorized
            }
            if errors.contains(where: { $0.extensions?.code == "BAD_USER_INPUT" }) {
                throw AmalitError.badUserInput(message)
            }
            throw AmalitError.graphQL(message)
        }
        guard let payload = decoded.data else {
            throw AmalitError.graphQL("The server returned no data.")
        }
        return payload
    }
}
