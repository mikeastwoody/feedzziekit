import Foundation

/// A single comment on an ``Idea``.
///
/// Wire shape (`GET /api/widget/ideas/{id}/comments` → `comments[]`,
/// `POST .../comments` → `comment`):
/// ```json
/// {
///   "id": "uuid",
///   "content": "…",
///   "author_name": "Ada | null",
///   "is_admin": false,            // true = team reply (badge)
///   "parent_id": "uuid | null",   // threading
///   "created_at": "2026-06-17T…Z"
/// }
/// ```
///
/// > Important: The comments API **never** returns `anonymous_id` (privacy), so
/// > this model has no such field. Decoded with `.convertFromSnakeCase`, so
/// > `author_name` / `is_admin` / `parent_id` map onto the camelCase properties.
public struct Comment: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let content: String
    /// Display name pulled from the author's `identify` profile, or `nil` if anonymous.
    public let authorName: String?
    /// `true` when the comment is a reply from the org's team (renders a badge).
    public let isAdmin: Bool
    /// The id of the comment this one replies to, or `nil` for a top-level comment.
    public let parentId: String?
    public let createdAt: Date

    public init(
        id: String,
        content: String,
        authorName: String? = nil,
        isAdmin: Bool = false,
        parentId: String? = nil,
        createdAt: Date
    ) {
        self.id = id
        self.content = content
        self.authorName = authorName
        self.isAdmin = isAdmin
        self.parentId = parentId
        self.createdAt = createdAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        content = try container.decode(String.self, forKey: .content)
        authorName = try container.decodeIfPresent(String.self, forKey: .authorName)
        isAdmin = container.value(.isAdmin, or: false)
        parentId = try container.decodeIfPresent(String.self, forKey: .parentId)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
    }
}

/// Envelope returned by `GET /api/widget/ideas/{id}/comments`.
///
/// Wire shape:
/// ```json
/// {
///   "comments": [ … ],
///   "pagination": { "page": 1, "per_page": 20, "total": 3, "total_pages": 1, "has_more": false }
/// }
/// ```
public struct CommentsResponse: Codable, Sendable, Hashable {
    public let comments: [Comment]
    public let pagination: Pagination?

    public init(comments: [Comment], pagination: Pagination? = nil) {
        self.comments = comments
        self.pagination = pagination
    }

    /// `pagination` that does not read is `nil`, as if the server sent none.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        comments = try container.decode([Comment].self, forKey: .comments)
        pagination = try? container.decodeIfPresent(Pagination.self, forKey: .pagination)
    }
}

/// Result of `POST /api/widget/ideas/{id}/comments`.
///
/// Wire shape: `{ "comment": { … }, "pending": false }`.
///
/// When `pending == true` the project moderates comments: the new comment is
/// **not** yet visible in the approved list and the UI surfaces a "pending
/// review" notice rather than optimistically inserting it.
public struct PostedComment: Sendable, Hashable {
    public let comment: Comment
    public let pending: Bool

    public init(comment: Comment, pending: Bool) {
        self.comment = comment
        self.pending = pending
    }
}
