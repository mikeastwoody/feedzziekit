import Foundation

/// A category/tag attached to an ``Idea`` (e.g. "UI", "Performance").
///
/// Wire shape: `{ "name": "UI", "color": "#6366f1" }`.
public struct Topic: Codable, Sendable, Hashable {
    /// Display name of the topic.
    public let name: String
    /// Hex color string (e.g. `"#6366f1"`).
    public let color: String

    public init(name: String, color: String) {
        self.name = name
        self.color = color
    }

    /// `color` is nullable on the server: without one, the server's own default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        color = container.value(.color, or: "#6366f1")
    }
}
