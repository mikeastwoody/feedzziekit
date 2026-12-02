import Foundation

// MARK: - Response stub

/// A single enqueued HTTP response for ``MockURLProtocol``, or a connection
/// that fails before any response (``failure(_:)``).
struct MockResponse: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    /// The connection fails with this error instead of answering.
    var failure: URLError.Code?

    init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }

    /// The connection fails with `code` before any response, as
    /// `NSURLErrorNetworkConnectionLost` (-1005) does on coming back from the
    /// background.
    static func failure(_ code: URLError.Code) -> MockResponse {
        var response = MockResponse(statusCode: 0)
        response.failure = code
        return response
    }

    static func json(statusCode: Int, string: String) -> MockResponse {
        MockResponse(
            statusCode: statusCode,
            headers: ["Content-Type": "application/json"],
            body: Data(string.utf8)
        )
    }
}

// MARK: - Per-test state

/// Holds the response queue and captured requests for one test's mock session.
///
/// `@unchecked Sendable` — all mutable state is guarded by `NSLock`.
final class MockURLProtocolState: @unchecked Sendable {
    /// Unique token embedded in the session configuration so `MockURLProtocol`
    /// can find the right `MockURLProtocolState` without accessing the session object.
    let token: String

    private let lock = NSLock()
    private var _responses: [MockResponse] = []
    private var _capturedRequests: [URLRequest] = []
    private var _handler: (@Sendable (URLRequest) -> MockResponse?)?

    init() {
        token = UUID().uuidString
    }

    func enqueue(_ response: MockResponse) {
        lock.withLock { _responses.append(response) }
    }

    func enqueueAll(_ responses: [MockResponse]) {
        lock.withLock { _responses.append(contentsOf: responses) }
    }

    fileprivate func dequeue() -> MockResponse? {
        lock.withLock {
            guard !_responses.isEmpty else { return nil }
            return _responses.removeFirst()
        }
    }

    /// Answers each request with `handler`, a server with state of its own,
    /// before the queue: a request it answers `nil` takes the next queued
    /// response. It receives the request as captured, with its body.
    func respond(with handler: @escaping @Sendable (URLRequest) -> MockResponse?) {
        lock.withLock { _handler = handler }
    }

    fileprivate var handler: (@Sendable (URLRequest) -> MockResponse?)? {
        lock.withLock { _handler }
    }

    @discardableResult
    fileprivate func capture(_ request: URLRequest) -> URLRequest {
        // URLSession moves `httpBody` into `httpBodyStream` before the request
        // reaches a URLProtocol, so `request.httpBody` is nil here. Reconstruct
        // the body from the stream so tests can assert on the JSON payload.
        var captured = request
        if captured.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data()
            let bufferSize = 4096
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
                let read = stream.read(buffer, maxLength: bufferSize)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            if !data.isEmpty { captured.httpBody = data }
        }
        lock.withLock { _capturedRequests.append(captured) }
        return captured
    }

    var capturedRequests: [URLRequest] {
        lock.withLock { _capturedRequests }
    }

    var requestCount: Int {
        lock.withLock { _capturedRequests.count }
    }

    func reset() {
        lock.withLock {
            _responses.removeAll()
            _capturedRequests.removeAll()
            _handler = nil
        }
    }

    // MARK: - Configuration builder

    /// Creates an ephemeral `URLSessionConfiguration` that routes all requests
    /// through `MockURLProtocol` and back to this state instance.
    ///
    /// The token is stashed in `httpAdditionalHeaders` under the key
    /// `X-Mock-Token`; `MockURLProtocol` reads it to look up the right state.
    func makeConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        // Store the token so startLoading() can resolve back to this state.
        var headers = config.httpAdditionalHeaders as? [String: String] ?? [:]
        headers["X-Mock-Token"] = token
        config.httpAdditionalHeaders = headers
        MockURLProtocol.register(self)
        return config
    }

    func unregister() {
        MockURLProtocol.unregister(token: token)
    }
}

// MARK: - URLProtocol subclass

/// `URLProtocol` mock that fulfils requests from a `MockURLProtocolState`.
///
/// State lookup uses `X-Mock-Token` injected into `httpAdditionalHeaders` by
/// `MockURLProtocolState.makeConfiguration()`, so multiple concurrent sessions
/// in different tests never cross-contaminate.
final class MockURLProtocol: URLProtocol, @unchecked Sendable {

    // MARK: Class-level registry (lock-guarded)

    private static let registryLock = NSLock()
    // guarded by registryLock; nonisolated(unsafe) satisfies Swift 6
    private nonisolated(unsafe) static var registry: [String: MockURLProtocolState] = [:]

    static func register(_ state: MockURLProtocolState) {
        registryLock.lock()
        registry[state.token] = state
        registryLock.unlock()
    }

    static func unregister(token: String) {
        registryLock.lock()
        registry.removeValue(forKey: token)
        registryLock.unlock()
    }

    // MARK: - URLProtocol

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let token = request.value(forHTTPHeaderField: "X-Mock-Token") ?? ""
        let state = MockURLProtocol.registryLock.withLock {
            MockURLProtocol.registry[token]
        }

        let captured = state?.capture(request) ?? request

        let mock = state?.handler?(captured) ?? state?.dequeue() ?? MockResponse(statusCode: 500, body: Data())

        if let failure = mock.failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure))
            return
        }

        let url = request.url ?? URL(string: "https://feedzzie.com")!
        let httpResponse = HTTPURLResponse(
            url: url,
            statusCode: mock.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: mock.headers
        )!

        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: mock.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
