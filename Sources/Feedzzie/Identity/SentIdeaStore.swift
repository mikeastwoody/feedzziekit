import Foundation

/// An idea this device sent, as "My ideas" shows it: its title, when it was
/// sent, and how it stood the last time the server said.
///
/// Only what the screen draws is kept: no description, no email, no author.
/// The status and vote count are those of the public board, the last time the
/// server listed the idea there.
struct SentIdea: Codable, Sendable, Hashable, Identifiable {
    /// Where the idea stands, as far as this device knows.
    enum Review: String, Codable, Sendable {
        /// Awaiting the team's review: on the board only on this device.
        case inReview
        /// Approved and public on the board.
        case published
        /// Not on the board: rejected, deleted or made private
        /// (`GET /api/widget/ideas/status` answers `gone`).
        case notPublished
        /// Not known yet: an id 0.2.x or 0.3.0 kept without its review state.
        case unknown

        init(from decoder: any Decoder) throws {
            let value = try? decoder.singleValueContainer().decode(String.self)
            self = value.flatMap(Review.init(rawValue:)) ?? .unknown
        }
    }

    let id: String
    /// `nil` for an id an older version of the SDK kept without its title
    /// (``BoardModerationStore/ownIdeaIDs``): it shows once the server lists
    /// it on the board, with the title there.
    var title: String?
    /// When this device sent it; for an id kept without it, when the server
    /// says it was created.
    var sentAt: Date?
    var review: Review
    /// The idea's status on the board, the last time the server listed it.
    var status: IdeaStatus?
    /// The idea's votes, the last time the server listed it.
    var voteCount: Int?
    /// Whether the server ever listed it as public, so an idea taken down
    /// later says so instead of "not published".
    var wasPublished: Bool

    init(
        id: String,
        title: String?,
        sentAt: Date?,
        review: Review,
        status: IdeaStatus? = nil,
        voteCount: Int? = nil,
        wasPublished: Bool = false
    ) {
        self.id = id
        self.title = title
        self.sentAt = sentAt
        self.review = review
        self.status = status
        self.voteCount = voteCount
        self.wasPublished = wasPublished
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, sentAt, review, status, voteCount, wasPublished
    }

    /// Tolerant past the id: a field that does not read takes the value that
    /// keeps the idea, as the server's own rows do.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try? container.decodeIfPresent(String.self, forKey: .title)
        sentAt = try? container.decodeIfPresent(Date.self, forKey: .sentAt)
        review = container.value(.review, or: .unknown)
        status = try? container.decodeIfPresent(IdeaStatus.self, forKey: .status)
        voteCount = try? container.decodeIfPresent(Int.self, forKey: .voteCount)
        wasPublished = container.value(.wasPublished, or: false)
    }

    /// Whether "My ideas" can draw it: it has a title.
    var isShown: Bool {
        title?.isEmpty == false
    }
}

/// The ideas this device sent, for "My ideas": each one stays through the
/// team's review, approved or not, until ``capacity`` newer ones push it out.
///
/// ``PendingIdeaStore`` keeps an idea only while it awaits review, for the
/// board's "In review" rows, and forgets it once the server lists it or says it
/// is approved or gone. This record keeps it, with how it stands.
///
/// Like the SDK's other stores it lives in the SDK's own `UserDefaults` suite
/// (`com.feedzzie.sdk`) under a fully qualified key, and only on this device.
/// Nothing in it reaches the server but the ideas' ids, to ask how each one
/// stands (`GET /api/widget/ideas?ids=` and `GET /api/widget/ideas/status`).
/// A host that empties the suite while the app runs empties it too
/// (``FZSuiteCopy``).
///
/// **Upgrading from 0.2.x or 0.3.0**, which kept no such record: the first time
/// it opens on a device it starts from what those versions left in the suite,
/// read by their keys, and changes neither. The ideas awaiting review
/// (`com.feedzzie.sdk.pendingIdeas`) keep their title and date, "In review";
/// the other ids of ideas this device sent (`com.feedzzie.sdk.ownIdeaIDs`)
/// have no title, and show once the server lists them as public, with the
/// board's title.
///
/// Test-injectable: pass an isolated suite, or `nil` to keep everything in
/// memory, and a clock.
@MainActor
final class SentIdeaStore {
    /// The store the SDK's views use.
    static let shared = SentIdeaStore()

    /// How many ideas the record keeps at most, the newest: 100. A person
    /// rarely sends more from one device, and "My ideas" asks about every one
    /// still in review or public each time it loads, 20 to a request.
    static let capacity = 100

    /// Fully qualified keys: this record's, and those 0.2.x and 0.3.0 wrote,
    /// which it starts from on a device that has no record yet.
    enum Key {
        static let sentIdeas = "com.feedzzie.sdk.sentIdeas"
        /// ``PendingIdeaStore``'s: `[PendingIdea]` as JSON.
        static let pendingIdeas = "com.feedzzie.sdk.pendingIdeas"
        /// ``BoardModerationStore``'s: the ids of the ideas this device sent.
        static let ownIdeaIDs = "com.feedzzie.sdk.ownIdeaIDs"
    }

    /// Every idea kept, newest first, those with no title yet included.
    private(set) var ideas: [SentIdea] {
        get { ideasCopy.value }
        set { ideasCopy.value = newValue }
    }

    private let ideasCopy: FZSuiteCopy<[SentIdea]>

    /// The wait between loads of "My ideas" on this record
    /// (``FZRefreshCooldown``): every opening of the screen shares it, so
    /// opening it again within the wait sends nothing. Only in memory.
    var refreshCooldown: FZRefreshCooldown

    /// The load of "My ideas" running on this record, if any: one runs at a
    /// time, and a screen that loads while it runs waits for it instead of
    /// sending again. Only in memory.
    var runningLoad: Task<Void, Never>?

    private let now: () -> Date

    /// - Parameters:
    ///   - defaults: the backing store. Defaults to the SDK's suite
    ///     (`com.feedzzie.sdk`); `nil` keeps everything in memory.
    ///   - now: the clock that dates the ideas sent.
    ///   - clock: the time now for ``refreshCooldown``; tests pass a clock of
    ///     their own.
    init(
        defaults: UserDefaults? = SubscriptionStore.defaultSuite(),
        now: @escaping () -> Date = Date.init,
        clock: @escaping () -> ContinuousClock.Instant = { ContinuousClock().now }
    ) {
        self.now = now
        refreshCooldown = FZRefreshCooldown(now: clock)
        ideasCopy = FZSuiteCopy(list: Key.sentIdeas, in: defaults)
        // Only when it opens: a suite emptied later starts empty, and the
        // keys of older versions went with it.
        if let defaults, defaults.data(forKey: Key.sentIdeas) == nil {
            ideas = Self.ideasLeftByOlderVersions(in: defaults)
            write()
        }
    }

    /// The ideas "My ideas" shows, newest first: those with a title.
    var shown: [SentIdea] {
        ideas.filter(\.isShown)
    }

    /// The ids of every idea kept, newest first.
    var ids: [String] {
        ideas.map(\.id)
    }

    /// The ids to ask the server about, newest first: every idea kept but
    /// those not published, a final state.
    var idsToAsk: [String] {
        ideas.filter { $0.review != .notPublished }.map(\.id)
    }

    // MARK: - Sending

    /// Records `idea`, just sent: in review when the server said `pending`,
    /// public otherwise (a board that publishes at once, or an older server
    /// that sends no `pending`, whose board shows the idea at once).
    func record(_ idea: Idea, pending: Bool?) {
        let isPending = pending == true
        let sent = SentIdea(
            id: idea.id,
            title: idea.title,
            sentAt: now(),
            review: isPending ? .inReview : .published,
            status: isPending ? nil : idea.status,
            voteCount: isPending ? nil : idea.voteCount,
            wasPublished: !isPending
        )
        ideas.removeAll { Self.same($0.id, idea.id) }
        ideas.insert(sent, at: 0)
        write()
    }

    // MARK: - What the server says

    /// Takes in the public rows the server answered for ideas kept here
    /// (`GET /api/widget/ideas?ids=`): each one is public, with its status,
    /// votes and title as the board shows them. Rows of other ideas are
    /// ignored.
    func update(published rows: [Idea]) {
        guard !rows.isEmpty else { return }
        var changed = false
        for row in rows {
            guard let index = index(of: row.id) else { continue }
            var idea = ideas[index]
            idea.title = row.title
            idea.sentAt = idea.sentAt ?? row.createdAt
            idea.review = .published
            idea.status = row.status
            idea.voteCount = row.voteCount
            idea.wasPublished = true
            if idea != ideas[index] {
                ideas[index] = idea
                changed = true
            }
        }
        guard changed else { return }
        sortNewestFirst()
        write()
    }

    /// Takes in how the review of ideas kept here stands
    /// (`GET /api/widget/ideas/status`): pending is in review, gone is not
    /// published, and approved is public (its status and votes stay the last
    /// ones listed). An idea with no title that is pending or gone is
    /// forgotten: the server will never list it with one.
    func update(reviews: [String: IdeaReviewStatus]) {
        guard !reviews.isEmpty else { return }
        let byID = Dictionary(reviews.map { ($0.key.lowercased(), $0.value) }) { _, new in new }
        var kept: [SentIdea] = []
        for var idea in ideas {
            guard let review = byID[idea.id.lowercased()] else {
                kept.append(idea)
                continue
            }
            switch review {
            case .pending: idea.review = .inReview
            case .gone: idea.review = .notPublished
            case .approved: idea.review = .published
            }
            if idea.isShown || review == .approved {
                kept.append(idea)
            }
        }
        guard kept != ideas else { return }
        ideas = kept
        write()
    }

    // MARK: - Storage

    private func index(of id: String) -> Int? {
        ideas.firstIndex { Self.same($0.id, id) }
    }

    /// Ids compare without case: the server lowercases them, and an id typed
    /// by a host or a test may not be.
    private static func same(_ a: String, _ b: String) -> Bool {
        a.caseInsensitiveCompare(b) == .orderedSame
    }

    /// Newest first; an idea with no date yet goes last, in its order.
    private func sortNewestFirst() {
        let order = Dictionary(ideas.enumerated().map { ($0.element.id, $0.offset) }) { first, _ in first }
        ideas.sort { a, b in
            switch (a.sentAt, b.sentAt) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return order[a.id, default: 0] < order[b.id, default: 0]
            }
        }
    }

    private func write() {
        if ideas.count > Self.capacity {
            ideas.removeLast(ideas.count - Self.capacity)
        }
        ideasCopy.write()
    }

    /// What 0.2.x and 0.3.0 left on this device, read by their keys and left
    /// as they are: each idea awaiting review with its title and date, then
    /// the other ideas this device sent, with neither.
    private static func ideasLeftByOlderVersions(in defaults: UserDefaults) -> [SentIdea] {
        let pending = defaults.data(forKey: Key.pendingIdeas)
            .flatMap { try? JSONDecoder().decode([FZLossy<PendingIdea>].self, from: $0) }?
            .compactMap(\.value) ?? []
        var ideas = pending.map {
            SentIdea(id: $0.id, title: $0.title, sentAt: $0.submittedAt, review: .inReview)
        }
        let known = Set(ideas.map { $0.id.lowercased() })
        let own = (defaults.stringArray(forKey: Key.ownIdeaIDs) ?? [])
            .filter { !known.contains($0.lowercased()) }
            .sorted()
        ideas.append(contentsOf: own.map { SentIdea(id: $0, title: nil, sentAt: nil, review: .unknown) })
        return ideas
    }
}
