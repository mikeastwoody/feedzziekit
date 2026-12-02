import Foundation
@preconcurrency import Network

/// A real HTTP server on the loopback interface, for tests that need a real
/// socket rather than a `URLProtocol` mock.
///
/// It either answers every request with `200` and a fixed JSON body, or
/// accepts each connection and never answers, as a host whose answers an ISP
/// drops does.
///
/// `@unchecked Sendable`: `held` is guarded by `lock`; the listener and its
/// connections run on `queue`.
final class LocalHTTPServer: @unchecked Sendable {
    enum Behavior: Sendable {
        case answer(json: String)
        case neverAnswer
    }

    /// Set once, by ``start(_:)``, before the server is handed out.
    private(set) var port: UInt16 = 0
    private let listener: NWListener
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var held: [NWConnection] = []

    /// The base URL of the server, `http://127.0.0.1:<port>`.
    var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    private init(listener: NWListener, queue: DispatchQueue) {
        self.listener = listener
        self.queue = queue
    }

    /// Starts a server on a free loopback port and returns once it listens.
    static func start(_ behavior: Behavior) async throws -> LocalHTTPServer {
        let parameters = NWParameters.tcp
        // Loopback only, so no firewall prompt and nothing outside the Mac.
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "LocalHTTPServer")
        let server = LocalHTTPServer(listener: listener, queue: queue)
        listener.newConnectionHandler = { [server] connection in
            server.accept(connection, behavior)
        }
        let once = Once()
        server.port = try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    once.run { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error):
                    once.run { continuation.resume(throwing: error) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        return server
    }

    func stop() {
        listener.cancel()
        let connections = lock.withLock { () -> [NWConnection] in
            defer { held.removeAll() }
            return held
        }
        connections.forEach { $0.cancel() }
    }

    private func accept(_ connection: NWConnection, _ behavior: Behavior) {
        lock.withLock { held.append(connection) }
        connection.start(queue: queue)
        guard case .answer(let json) = behavior else { return }
        readRequest(connection, buffer: Data(), json: json)
    }

    /// Reads until the end of the request's headers (a GET has no body), then
    /// answers and closes.
    private func readRequest(_ connection: NWConnection, buffer: Data, json: String) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, isComplete, error in
            var received = buffer
            if let data { received.append(data) }
            if received.range(of: Data("\r\n\r\n".utf8)) != nil {
                let body = Data(json.utf8)
                let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n"
                    + "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            } else if error == nil, !isComplete {
                readRequest(connection, buffer: received, json: json)
            } else {
                connection.cancel()
            }
        }
    }
}

/// Runs a closure once, from any thread.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ body: () -> Void) {
        let first = lock.withLock { () -> Bool in
            defer { done = true }
            return !done
        }
        if first { body() }
    }
}
