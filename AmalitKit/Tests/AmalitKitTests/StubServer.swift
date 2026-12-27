import Foundation

/// Answers every `URLSession.shared` request from `respond` and records the
/// GraphQL queries it saw, so no test touches the network.
final class StubServer: URLProtocol {
    struct Request {
        let query: String
        let variables: [String: Any]
    }

    static var respond: (Request) -> String = { _ in "{}" }
    private(set) static var requests: [Request] = []

    static func start(respond: @escaping (Request) -> String) {
        requests = []
        self.respond = respond
        URLProtocol.registerClass(StubServer.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(StubServer.self)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let body = Self.body(of: request)
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let recorded = Request(
            query: json["query"] as? String ?? "",
            variables: json["variables"] as? [String: Any] ?? [:]
        )
        Self.requests.append(recorded)

        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.respond(recorded).utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession hands a URLProtocol the body as a stream, not as `httpBody`.
    private static func body(of request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(buffer, count: count)
        }
        return data
    }
}
