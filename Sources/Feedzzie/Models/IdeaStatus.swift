import Foundation

/// Status of an idea on the Feedzzie roadmap.
///
/// Decoded from the snake_case strings returned by `/api/widget/*`
/// (e.g. `"under_consideration"`). Decoding is **lenient**: any value the
/// backend introduces in the future that this SDK does not yet know about is
/// preserved as ``unknown(_:)`` so decoding never throws on a new status.
public enum IdeaStatus: Codable, Sendable, Hashable {
    case open
    case underConsideration
    /// The team plans to build it (`planned`).
    case planned
    case inProgress
    case shipped
    case closed
    case unlikelyToBuild
    /// A status string returned by the backend that this SDK version does not
    /// model yet. The associated value is the raw wire string.
    case unknown(String)

    /// The statuses of the board's status tabs, after "All", in that order:
    /// an idea's way to shipping. Ideas in any other status show only under
    /// "All", with their label.
    public static let flow: [IdeaStatus] = [
        .open,
        .planned,
        .inProgress,
        .shipped,
    ]

    /// The raw snake_case string as sent over the wire.
    public var rawValue: String {
        switch self {
        case .open: return "open"
        case .underConsideration: return "under_consideration"
        case .planned: return "planned"
        case .inProgress: return "in_progress"
        case .shipped: return "shipped"
        case .closed: return "closed"
        case .unlikelyToBuild: return "unlikely_to_build"
        case .unknown(let value): return value
        }
    }

    /// Maps a wire string to a known case, falling back to ``unknown(_:)``.
    public init(rawValue: String) {
        switch rawValue {
        case "open": self = .open
        case "under_consideration": self = .underConsideration
        case "planned": self = .planned
        case "in_progress": self = .inProgress
        case "shipped": self = .shipped
        case "closed": self = .closed
        case "unlikely_to_build": self = .unlikelyToBuild
        default: self = .unknown(rawValue)
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self.init(rawValue: raw)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
