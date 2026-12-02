import Foundation

/// A single feedback idea on the Feedzzie board.
///
/// Wire shape (`GET /api/widget/ideas` → `ideas[]`, `POST` → `idea`):
/// ```json
/// {
///   "id": "uuid",
///   "title": "Dark mode",
///   "description": "… | null",
///   "status": "open",
///   "vote_count": 12,
///   "comment_count": 3,
///   "created_at": "2026-06-17T10:00:00.000Z",
///   "topic": { "name": "UI", "color": "#6366f1" }  // or null
/// }
/// ```
///
/// Decoded with a `.convertFromSnakeCase` key strategy, so wire keys like
/// `vote_count` map onto the camelCase properties below automatically.
///
/// `subscribed`, `shippedAt` (`shipped_at`) and `releaseNote` (`release_note`)
/// belong to the closed loop, which is internal until the server serves it.
///
/// Decoding is tolerant where a row can do without the value: a vote or comment
/// count the server leaves out or sends as `null` reads as 0, a topic that
/// cannot be read counts as none, and `description`, `subscribed`,
/// `shipped_at`, `release_note` and `author_ref` of another type read as
/// `nil`. `id`, `title`, `status` and `created_at` are required: an idea
/// without one of them does not read, and a list of ideas leaves it out and
/// keeps the others.
///
/// `authorRef` (`author_ref`) is an opaque reference to whoever sent the idea,
/// the same for every idea of one author and never their anonymous id. It
/// lets the user block that author on this device. Older servers do not send
/// it: then it is `nil` and the "Block author" action does not show.
public struct Idea: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let title: String
    public let description: String?
    public let status: IdeaStatus
    public let voteCount: Int
    public let commentCount: Int
    public let createdAt: Date
    public let topic: Topic?
    /// Whether the current anonymous user is subscribed to this idea's ship
    /// notification. `nil` when the response did not carry the flag.
    let subscribed: Bool?
    /// When the idea shipped (changelog entries only). `nil` otherwise.
    let shippedAt: Date?
    /// The release note attached when the idea shipped (changelog entries only).
    let releaseNote: String?
    /// An opaque reference to whoever sent the idea, for "Block author".
    /// `nil` when the server does not send one.
    public let authorRef: String?

    public init(
        id: String,
        title: String,
        description: String? = nil,
        status: IdeaStatus,
        voteCount: Int,
        commentCount: Int,
        createdAt: Date,
        topic: Topic? = nil,
        authorRef: String? = nil
    ) {
        self.init(
            id: id,
            title: title,
            description: description,
            status: status,
            voteCount: voteCount,
            commentCount: commentCount,
            createdAt: createdAt,
            topic: topic,
            subscribed: nil,
            shippedAt: nil,
            releaseNote: nil,
            authorRef: authorRef
        )
    }

    /// An idea with the closed loop's fields.
    init(
        id: String,
        title: String,
        description: String? = nil,
        status: IdeaStatus,
        voteCount: Int,
        commentCount: Int,
        createdAt: Date,
        topic: Topic? = nil,
        subscribed: Bool?,
        shippedAt: Date? = nil,
        releaseNote: String? = nil,
        authorRef: String? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.status = status
        self.voteCount = voteCount
        self.commentCount = commentCount
        self.createdAt = createdAt
        self.topic = topic
        self.subscribed = subscribed
        self.shippedAt = shippedAt
        self.releaseNote = releaseNote
        self.authorRef = authorRef
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        description = try? container.decodeIfPresent(String.self, forKey: .description)
        status = try container.decode(IdeaStatus.self, forKey: .status)
        // The server may send them as `null`.
        voteCount = container.value(.voteCount, or: 0)
        commentCount = container.value(.commentCount, or: 0)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        topic = try? container.decodeIfPresent(Topic.self, forKey: .topic)
        // What a row can do without: of another type, it reads as none.
        subscribed = try? container.decodeIfPresent(Bool.self, forKey: .subscribed)
        shippedAt = try? container.decodeIfPresent(Date.self, forKey: .shippedAt)
        releaseNote = try? container.decodeIfPresent(String.self, forKey: .releaseNote)
        authorRef = try? container.decodeIfPresent(String.self, forKey: .authorRef)
    }
}

/// Result of `POST /api/widget/ideas`.
///
/// Wire shape: `{ "idea": { … }, "pending": true }`, the same as a posted
/// comment's (``PostedComment``).
///
/// When `pending == true` the board reviews each idea before it is public: the
/// new idea is not in the approved list yet, and the board keeps it on this
/// device with an "In review" label until it is. An older server sends no
/// `pending`: then it is `nil`, and the board shows the idea at once, as
/// before.
public struct PostedIdea: Sendable, Hashable {
    public let idea: Idea
    public let pending: Bool?

    public init(idea: Idea, pending: Bool?) {
        self.idea = idea
        self.pending = pending
    }
}

/// How the team's review of an idea stands, from
/// `GET /api/widget/ideas/status`.
///
/// A value this SDK does not know decodes as ``pending``: the board has no
/// reason to forget the idea, so it keeps showing it "In review" on the device
/// that sent it until the server lists it or says it is approved or gone, 90
/// days at most. It never reads as ``gone``, which would hide the idea.
public enum IdeaReviewStatus: String, Decodable, Sendable, Hashable {
    /// Approved and visible on the board.
    case approved
    /// Still awaiting review.
    case pending
    /// Rejected, deleted, private, or not on the board of the public key.
    case gone

    public init(from decoder: any Decoder) throws {
        let value = try? decoder.singleValueContainer().decode(String.self)
        self = value.flatMap(IdeaReviewStatus.init(rawValue:)) ?? .pending
    }
}
