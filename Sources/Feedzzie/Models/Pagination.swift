import Foundation

/// Pagination metadata returned by list endpoints.
///
/// Wire shape:
/// `{ "page": 1, "per_page": 20, "total": 57, "total_pages": 3, "has_more": true }`.
public struct Pagination: Codable, Sendable, Hashable {
    public let page: Int
    public let perPage: Int
    public let total: Int
    public let totalPages: Int
    public let hasMore: Bool

    public init(page: Int, perPage: Int, total: Int, totalPages: Int, hasMore: Bool) {
        self.page = page
        self.perPage = perPage
        self.total = total
        self.totalPages = totalPages
        self.hasMore = hasMore
    }
}

/// Envelope returned by `GET /api/widget/ideas`.
///
/// Wire shape:
/// ```json
/// {
///   "ideas": [ … ],
///   "total": 57,
///   "hasMore": true,
///   "pagination": { … },
///   "counts": { "all": 57, "open": 20, … }
/// }
/// ```
///
/// Note: `hasMore` is camelCase on the wire (top level) while the nested
/// `pagination.has_more` is snake_case. Both resolve correctly under the
/// `.convertFromSnakeCase` strategy.
///
/// Only `ideas` is required, and each idea in it is read on its own: one that
/// does not read is left out and the others are kept. `pagination` or
/// `counts` that do not read are `nil`, as from a server that sends none (the
/// tabs then show no numbers), and `total` and `hasMore` fall back on
/// `pagination`, then on the ideas received.
public struct IdeasResponse: Codable, Sendable, Hashable {
    public let ideas: [Idea]
    public let total: Int
    public let hasMore: Bool
    public let pagination: Pagination?
    /// How many ideas the board shows in all and in each status, whatever the
    /// page, status filter and order asked for. `nil` from a server that does
    /// not send them.
    public let counts: IdeaCounts?
    /// How many elements of `ideas` did not read and were left out: the
    /// board's first page, none of whose ideas reads, is a page with no
    /// answer, not an empty board.
    let ideasLeftOut: Int

    private enum CodingKeys: String, CodingKey {
        case ideas, total, hasMore, pagination, counts
    }

    public init(
        ideas: [Idea],
        total: Int,
        hasMore: Bool,
        pagination: Pagination? = nil,
        counts: IdeaCounts? = nil
    ) {
        self.ideas = ideas
        self.total = total
        self.hasMore = hasMore
        self.pagination = pagination
        self.counts = counts
        ideasLeftOut = 0
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let (ideas, leftOut) = try container.elements(Idea.self, forKey: .ideas, element: "idea")
        let pagination = try? container.decodeIfPresent(Pagination.self, forKey: .pagination)
        self.ideas = ideas
        ideasLeftOut = leftOut
        self.pagination = pagination
        counts = try? container.decodeIfPresent(IdeaCounts.self, forKey: .counts)
        total = container.value(.total, or: pagination?.total ?? ideas.count)
        hasMore = container.value(.hasMore, or: pagination?.hasMore ?? false)
    }
}

/// Envelope returned by `GET /api/widget/changelog` — the "you asked, we built"
/// feed of shipped ideas.
///
/// Wire shape:
/// ```json
/// {
///   "entries": [ { …idea fields…, "shipped_at": "…", "release_note": "…" } ],
///   "pagination": { … }
/// }
/// ```
///
/// Each entry is a full ``Idea`` that additionally carries `shipped_at` /
/// `release_note` (decoded into ``Idea/shippedAt`` / ``Idea/releaseNote``).
/// Each entry is read on its own: one that does not read is left out.
struct ChangelogResponse: Codable, Sendable, Hashable {
    let entries: [Idea]
    let pagination: Pagination?

    init(entries: [Idea], pagination: Pagination? = nil) {
        self.entries = entries
        self.pagination = pagination
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entries = try container.elements(Idea.self, forKey: .entries, element: "idea").values
        pagination = try container.decodeIfPresent(Pagination.self, forKey: .pagination)
    }
}
