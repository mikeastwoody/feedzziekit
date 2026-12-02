import CryptoKit
import Foundation

/// An idea as the board's saved copy keeps it: only what the board shows to
/// anyone, never what this device did with it (its own vote, its follow).
struct FZSavedIdea: Codable, Sendable, Hashable {
    let id: String
    let title: String
    let description: String?
    let status: IdeaStatus
    let voteCount: Int
    let commentCount: Int
    let createdAt: Date
    let topic: Topic?
    let authorRef: String?

    init(_ idea: Idea) {
        id = idea.id
        title = idea.title
        description = idea.description
        status = idea.status
        voteCount = idea.voteCount
        commentCount = idea.commentCount
        createdAt = idea.createdAt
        topic = idea.topic
        authorRef = idea.authorRef
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, description, status, voteCount, commentCount, createdAt, topic, authorRef
    }

    /// Tolerant past what a row needs (id, title, status, date), as the
    /// server's own rows are.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        description = try? container.decodeIfPresent(String.self, forKey: .description)
        status = try container.decode(IdeaStatus.self, forKey: .status)
        voteCount = container.value(.voteCount, or: 0)
        commentCount = container.value(.commentCount, or: 0)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        topic = try? container.decodeIfPresent(Topic.self, forKey: .topic)
        authorRef = try? container.decodeIfPresent(String.self, forKey: .authorRef)
    }

    /// The row the board draws.
    var idea: Idea {
        Idea(
            id: id,
            title: title,
            description: description,
            status: status,
            voteCount: voteCount,
            commentCount: commentCount,
            createdAt: createdAt,
            topic: topic,
            authorRef: authorRef
        )
    }
}

/// The board's first page of "All" by "Most voted", as it last loaded: what
/// the board shows, with a notice, when the server does not answer.
struct FZBoardCopy: Codable, Sendable {
    /// When the page loaded.
    let savedAt: Date
    /// ``BoardCopyStore/fingerprint(apiKey:baseURL:)`` of the board it is a
    /// copy of: another key or server never shows it.
    let fingerprint: String
    /// The status tabs' numbers as that page sent them.
    let counts: IdeaCounts?
    /// The page's ideas, in the server's order.
    let ideas: [FZSavedIdea]

    private enum CodingKeys: String, CodingKey {
        case savedAt, fingerprint, counts, ideas
    }

    init(savedAt: Date, fingerprint: String, counts: IdeaCounts?, ideas: [FZSavedIdea]) {
        self.savedAt = savedAt
        self.fingerprint = fingerprint
        self.counts = counts
        self.ideas = ideas
    }

    /// The date and fingerprint are required; an idea or the counts that do
    /// not read cost only themselves.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        savedAt = try container.decode(Date.self, forKey: .savedAt)
        fingerprint = try container.decode(String.self, forKey: .fingerprint)
        counts = try? container.decodeIfPresent(IdeaCounts.self, forKey: .counts)
        ideas = (try? container.decode([FZLossy<FZSavedIdea>].self, forKey: .ideas))?.compactMap(\.value) ?? []
    }
}

/// The copy of the board the board shows when its first load gets no answer
/// (no connection, a timeout, a 5xx, a 429, or a first page that does not
/// read), so it never opens blank because of an outage.
///
/// It holds the first page of "All" by "Most voted", as the server listed it,
/// with only public data: each idea's id, title, description, status, votes,
/// comment count, date, topic and author reference, plus the tabs' numbers,
/// the date it loaded and a SHA-256 of the public key and the server's URL.
/// Never what this device did with an idea.
///
/// At most ``maxIdeas`` ideas and ``maxBytes`` encoded: past that, ideas go
/// from its end, never part of a text. It lives ``lifetime`` at most; each
/// load of that page replaces it. It is forgotten when it expires, when the
/// key or the URL change, when the server refuses the board (401, 403, 404),
/// and when the app empties the SDK's suite.
///
/// Like the SDK's other stores it lives in the SDK's own `UserDefaults` suite
/// (`com.feedzzie.sdk`) under a fully qualified key, only on this device.
///
/// Test-injectable: pass an isolated suite, or `nil` to keep it in memory,
/// and a clock.
@MainActor
final class BoardCopyStore {
    /// The store the SDK's views use.
    static let shared = BoardCopyStore()

    /// The most ideas the copy keeps: one page of the board.
    static let maxIdeas = 20
    /// The most bytes the copy takes encoded: 128 KB. Typical boards take
    /// 2–10 KB; 20 ideas of 200 + 5000 characters would take more.
    static let maxBytes = 128 * 1024
    /// How long the copy shows at most: 30 days.
    static let lifetime: TimeInterval = 30 * 24 * 60 * 60

    enum Key {
        static let boardCopy = "com.feedzzie.sdk.boardCopy"
    }

    private let defaults: UserDefaults?
    private let now: () -> Date
    /// The copy, encoded, when there is no suite (tests).
    private var memory: Data?

    /// - Parameters:
    ///   - defaults: the backing store. Defaults to the SDK's suite
    ///     (`com.feedzzie.sdk`); `nil` keeps the copy in memory.
    ///   - now: the clock that dates and expires the copy.
    init(defaults: UserDefaults? = SubscriptionStore.defaultSuite(), now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
    }

    /// Whether the copy is written to a suite rather than kept in memory.
    var persists: Bool { defaults != nil }

    /// The board of `apiKey` on `baseURL`, as a SHA-256 in hex: the copy of
    /// one board never shows on another, and neither the key nor the URL is
    /// written.
    nonisolated static func fingerprint(apiKey: String, baseURL: URL) -> String {
        let digest = SHA256.hash(data: Data("\(apiKey)\n\(baseURL.absoluteString)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Keeps `ideas` (the first page of "All" by "Most voted") and `counts`
    /// as the copy of the board `fingerprint`, dated now, in place of any
    /// earlier copy.
    func save(_ ideas: [Idea], counts: IdeaCounts?, fingerprint: String) {
        var kept = ideas.prefix(Self.maxIdeas).map(FZSavedIdea.init)
        let encoder = JSONEncoder()
        while true {
            let copy = FZBoardCopy(savedAt: now(), fingerprint: fingerprint, counts: counts, ideas: kept)
            guard let data = try? encoder.encode(copy) else { return }
            if data.count <= Self.maxBytes || kept.isEmpty {
                write(data)
                return
            }
            kept.removeLast()
        }
    }

    /// The copy of the board `fingerprint`, or `nil`. A copy past its
    /// ``lifetime``, of another board, or that does not read is forgotten.
    func copy(for fingerprint: String) -> FZBoardCopy? {
        guard let data = read() else { return nil }
        guard let copy = try? JSONDecoder().decode(FZBoardCopy.self, from: data),
              copy.fingerprint == fingerprint,
              now().timeIntervalSince(copy.savedAt) < Self.lifetime
        else {
            remove()
            return nil
        }
        return copy
    }

    /// Forgets the copy.
    func remove() {
        memory = nil
        defaults?.removeObject(forKey: Key.boardCopy)
    }

    private func read() -> Data? {
        defaults.map { $0.data(forKey: Key.boardCopy) } ?? memory
    }

    private func write(_ data: Data) {
        if let defaults {
            defaults.set(data, forKey: Key.boardCopy)
        } else {
            memory = data
        }
    }
}
