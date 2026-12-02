import Foundation

/// HTTP method for a Feedzzie widget request.
enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case delete = "DELETE"
}

/// Describes a single request against the `/api/widget/*` surface and knows how
/// to turn itself into a `URLRequest` given the base URL and auth headers.
///
/// All Feedzzie widget endpoints live under `/api/widget/...`. Common headers
/// (`X-Feedzzie-Key`, optional `X-Feedzzie-Bundle-Id`, the SDK's own version
/// in `X-Feedzzie-SDK-Version`, and `Content-Type` for bodies) are injected
/// here so the client never has to repeat them.
struct Endpoint: Sendable {
    /// Path appended after `/api/widget`, with a leading slash (e.g. `/ideas`).
    let path: String
    let method: HTTPMethod
    /// Query items (used by GET endpoints; ignored for empty arrays).
    var queryItems: [URLQueryItem] = []
    /// JSON body bytes (used by POST/DELETE endpoints).
    var body: Data?
    /// A POST that only asks and changes nothing on the server (the batch
    /// lookups of votes and subscriptions), so it is a read like a GET.
    var postIsRead = false
    /// Headers of this request alone, such as `Idempotency-Key`.
    var headers: [String: String] = [:]

    /// Whether the request only reads, so the client sends it once more when
    /// the connection drops before its answer (``FeedzzieAPIClient``): a GET,
    /// or a POST that only asks.
    var isRead: Bool {
        method == .get || postIsRead
    }

    /// The fixed prefix every widget endpoint shares.
    private static let apiPrefix = "/api/widget"

    /// Builds the `URLRequest`.
    ///
    /// - Parameters:
    ///   - baseURL: e.g. `https://feedzzie.com`.
    ///   - apiKey: the `fz_pub_*` public key.
    ///   - bundleId: `Bundle.main.bundleIdentifier`, sent when present.
    ///   - timeout: request timeout in seconds.
    func urlRequest(
        baseURL: URL,
        apiKey: String,
        bundleId: String?,
        timeout: TimeInterval
    ) throws -> URLRequest {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(Self.apiPrefix + path),
            resolvingAgainstBaseURL: false
        ) else {
            throw FeedzzieError.network(underlying: "Could not construct URL for \(path).")
        }

        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }

        guard let url = components.url else {
            throw FeedzzieError.network(underlying: "Invalid URL components for \(path).")
        }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method.rawValue
        request.setValue(apiKey, forHTTPHeaderField: "X-Feedzzie-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // The SDK's version, not the app's: the same in every app built with
        // this release (``FZSDKVersion``).
        request.setValue(FZSDKVersion.current, forHTTPHeaderField: FZSDKVersion.header)

        if let bundleId, !bundleId.isEmpty {
            request.setValue(bundleId, forHTTPHeaderField: "X-Feedzzie-Bundle-Id")
        }

        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }

        return request
    }
}
