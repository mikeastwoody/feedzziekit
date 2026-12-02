import Foundation

/// A vote record, returned inside the `{ "vote": { … } }` payload from
/// `POST /api/widget/votes`.
///
/// The exact wire shape of the vote object is not fully pinned down in the
/// spec, so every field is optional and decoding is lenient — the SDK only
/// needs to know a vote was created, not its internals.
public struct Vote: Codable, Sendable, Hashable {
    public let id: String?
    public let ideaId: String?
    public let anonymousId: String?
    public let createdAt: Date?

    public init(
        id: String? = nil,
        ideaId: String? = nil,
        anonymousId: String? = nil,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.ideaId = ideaId
        self.anonymousId = anonymousId
        self.createdAt = createdAt
    }
}
