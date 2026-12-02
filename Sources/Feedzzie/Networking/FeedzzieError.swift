import Foundation

/// Errors surfaced by the Feedzzie networking layer.
///
/// Every error response from `/api/widget/*` has the shape
/// `{ "error": "message" }`; the message is parsed into the relevant case so
/// callers can show it directly. HTTP status codes map as follows:
///
/// | Status | Case |
/// |--------|------|
/// | 400 | ``validation(message:)`` |
/// | 401 | ``unauthorized`` |
/// | 403 | ``forbidden`` |
/// | 404 | ``notFound`` |
/// | 409 | ``conflict`` (already voted) |
/// | 429 | ``rateLimited(retryAfter:)`` |
/// | 5xx | ``server`` |
/// | other | ``unexpected(statusCode:message:)`` |
public enum FeedzzieError: Error, Sendable, LocalizedError, Equatable {
    /// 401 — invalid/missing/expired key. This is a configuration error.
    case unauthorized(message: String?)
    /// 403 — forbidden (bundle id not allowed, widget disabled, anonymous votes off).
    case forbidden(message: String?)
    /// 404 — not found (idea/org, or no vote to delete).
    case notFound(message: String?)
    /// 400 — validation failure (e.g. missing required email).
    case validation(message: String)
    /// 409 — conflict, i.e. the user already voted this idea.
    case conflict(message: String?)
    /// 429 — rate limited. `retryAfter` is the `Retry-After` header in seconds, if present.
    case rateLimited(retryAfter: TimeInterval?)
    /// 5xx — server error.
    case server(statusCode: Int, message: String?)
    /// An unhandled, non-retryable HTTP status the SDK does not map to a
    /// specific case (e.g. 418, 451). Distinct from ``validation(message:)`` so
    /// callers can tell a real 400 apart from an unexpected status.
    case unexpected(statusCode: Int, message: String?)
    /// A transport-level failure (no connectivity, timeout, cancelled, …).
    ///
    /// The underlying error is stored as a string so the case stays `Sendable`
    /// and `Equatable` without leaking a non-`Sendable` `Error`.
    case network(underlying: String)
    /// The response body could not be decoded into the expected shape.
    case decoding(message: String)

    public var errorDescription: String? {
        switch self {
        case .unauthorized(let message):
            return message ?? "Invalid or missing Feedzzie API key."
        case .forbidden(let message):
            return message ?? "This request is not allowed for the current configuration."
        case .notFound(let message):
            return message ?? "The requested resource was not found."
        case .validation(let message):
            return message
        case .conflict(let message):
            return message ?? "You have already voted on this idea."
        case .rateLimited(let retryAfter):
            if let retryAfter {
                return "Rate limit reached. Try again in \(Int(retryAfter))s."
            }
            return "Rate limit reached. Please try again shortly."
        case .server(let statusCode, let message):
            return message ?? "Server error (\(statusCode)). Please try again later."
        case .unexpected(let statusCode, let message):
            return message ?? "Unexpected response (\(statusCode))."
        case .network(let underlying):
            return "Network error: \(underlying)"
        case .decoding(let message):
            return "Failed to decode the server response: \(message)"
        }
    }

    /// Builds the appropriate error from an HTTP status code and (optional) parsed body message.
    ///
    /// Returns `nil` for 2xx status codes (no error).
    static func from(
        statusCode: Int,
        message: String?,
        retryAfter: TimeInterval?
    ) -> FeedzzieError? {
        switch statusCode {
        case 200...299:
            return nil
        case 400:
            return .validation(message: message ?? "The request was invalid.")
        case 401:
            return .unauthorized(message: message)
        case 403:
            return .forbidden(message: message)
        case 404:
            return .notFound(message: message)
        case 409:
            return .conflict(message: message)
        case 429:
            return .rateLimited(retryAfter: retryAfter)
        case 500...599:
            return .server(statusCode: statusCode, message: message)
        default:
            // Any other unhandled, non-retryable status → a distinct case so it
            // is not conflated with a real 400 validation error. The server
            // message (if any) is still surfaced.
            return .unexpected(statusCode: statusCode, message: message)
        }
    }
}
