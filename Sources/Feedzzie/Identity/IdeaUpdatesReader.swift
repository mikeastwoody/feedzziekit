import Foundation

/// "Notifications", between the record on the device (``IdeaUpdateStore``)
/// and what the server says: the board, its bell and
/// ``Feedzzie/ideaUpdatesCount()`` all go through it.
///
/// - **Which ideas.** The ideas this device sent (``follow(sent:)``) and those
///   the person voted on (``follow(vote:status:)``), until the vote is taken
///   back (``unfollowVote(_:)``).
/// - **What is news** (``FZIdeaUpdateRule``): an idea that moves forward to
///   planned, in progress or shipped; and an idea this device sent that is
///   closed or found unlikely to build. An idea the person only voted on says
///   nothing when it is declined. Each change is one notification, unread
///   until the person reads it (``markRead(_:)``, ``markAllRead()``).
/// - **Only a successful read changes anything.** The rows of a board page
///   that loaded (``takeIn(page:)``) and the answers of
///   `GET /api/widget/ideas?ids=` (``readFollowed(using:skipping:)``). A read
///   that fails changes nothing, so a network failure never notifies.
/// - **The first time** (``takeBaselineIfNeeded()``), the ideas "My ideas"
///   kept are followed from the status it last saw of each, so an idea sent
///   before this version that moved on since notifies once. A vote cast
///   before this version is followed, with no notification, the first time
///   the server says the person voted on it.
///
/// It reads the server at most once a minute (``interval``), whether the read
/// succeeds or fails, and one read at a time: a read asked for while another
/// runs waits for it. Nothing leaves
/// the device but the ideas' ids, on the same read "My ideas" uses.
///
/// Off while ``FeedzzieConfig/ideaUpdates`` is ``FeedzzieConfig/Visibility/hide``:
/// it then follows nothing, reads nothing and has no notifications.
@MainActor
final class FZIdeaUpdatesReader {
    /// The reader the SDK's views and ``Feedzzie/ideaUpdatesCount()`` use.
    static let shared = FZIdeaUpdatesReader()

    /// How long after a read of the followed ideas, successful or not, the
    /// next one waits: a minute, as the board's own reload does
    /// (``FZBoardFreshness``). Within it the board and
    /// ``Feedzzie/ideaUpdatesCount()`` use what the device has.
    static let interval: Duration = .seconds(60)

    /// The record on the device.
    let store: IdeaUpdateStore

    private let sent: SentIdeaStore
    private let pending: PendingIdeaStore
    private let moderation: BoardModerationStore
    private let clock: () -> ContinuousClock.Instant
    private let isOn: @MainActor () -> Bool

    /// The last row read of each idea followed, by lowercased id, so a
    /// notification of an idea the board did not load opens it. Only in
    /// memory.
    private var rows: [String: Idea] = [:]

    /// The read of the followed ideas running now, if any.
    private var running: Task<Void, Never>?

    /// When the last read of the followed ideas ended, whether it succeeded
    /// or failed: `nil` before the first.
    private var lastRead: ContinuousClock.Instant?

    /// - Parameters:
    ///   - store: the record of the ideas followed.
    ///   - sent: "My ideas"' record, for the baseline and for the ideas of
    ///     this device still in review.
    ///   - pending: the board's ideas of this device awaiting review, which
    ///     the server does not list yet and are not asked about.
    ///   - moderation: what this device keeps off the board, which never
    ///     shows news.
    ///   - clock: the time now for ``interval``; tests pass their own.
    ///   - isOn: whether the host shows the updates
    ///     (``FeedzzieConfig/ideaUpdates``); tests pass their own.
    init(
        store: IdeaUpdateStore = .shared,
        sent: SentIdeaStore = .shared,
        pending: PendingIdeaStore = .shared,
        moderation: BoardModerationStore = .shared,
        clock: @escaping () -> ContinuousClock.Instant = { ContinuousClock().now },
        isOn: @escaping @MainActor () -> Bool = { Feedzzie.config.ideaUpdates == .show }
    ) {
        self.store = store
        self.sent = sent
        self.pending = pending
        self.moderation = moderation
        self.clock = clock
        self.isOn = isOn
    }

    /// Whether the updates are on (``FeedzzieConfig/ideaUpdates``).
    var isEnabled: Bool { isOn() }

    // MARK: - Following

    /// Follows the ideas "My ideas" kept, once: each from the status it last
    /// saw, so one that moved on since notifies once. An idea still in review
    /// starts from open, where a public idea starts; one not published, or
    /// whose status "My ideas" never saw, is taken in with no notification
    /// the first time a read lists it.
    func takeBaselineIfNeeded() {
        guard isOn(), !store.hasTakenBaseline else { return }
        for idea in sent.ideas.reversed() where idea.review != .notPublished {
            store.follow(idea.id, isOwn: true, seen: Self.seen(of: idea))
        }
        store.recordBaselineTaken()
    }

    /// Follows `posted`, an idea this device just sent (or sent again): from
    /// open while it awaits review, from its status when it is public.
    func follow(sent posted: PostedIdea) {
        guard isOn() else { return }
        takeBaselineIfNeeded()
        let seen: IdeaStatus? = posted.pending == true ? .open : posted.idea.status
        store.follow(posted.idea.id, isOwn: true, seen: seen)
    }

    /// Follows `ideaID`, which the person voted on, from `status`, the one
    /// the board shows: the start its next change is compared with. Following
    /// it again changes nothing.
    func follow(vote ideaID: String, status: IdeaStatus?) {
        guard isOn() else { return }
        takeBaselineIfNeeded()
        store.follow(ideaID, isOwn: false, seen: status)
    }

    /// Stops following `ideaID`, whose vote the person took back, unless this
    /// device sent it.
    func unfollowVote(_ ideaID: String) {
        guard isOn() else { return }
        store.unfollowVote(ideaID)
    }

    // MARK: - Reading

    /// Takes in the rows of a board page that loaded: the followed ideas among
    /// them now stand as the page lists them, and the notifications of the
    /// ideas it lists that the board keeps off are forgotten, followed or
    /// not. A page says nothing of the ideas it does not list. Sends nothing.
    func takeIn(page rows: [Idea]) {
        guard isOn(), !rows.isEmpty else { return }
        takeBaselineIfNeeded()
        remember(rows.filter { store.follows($0.id) })
        store.takeIn(.init(listed: rows), isVisible: { self.moderation.isVisible($0) })
    }

    /// Asks the server how the followed ideas stand, those in `skipping`
    /// aside (the board's own rows, already taken in) and those of this
    /// device the board still shows in review, 20 ids a request
    /// (`GET /api/widget/ideas?ids=`), newest followed first; unless a read
    /// ended less than ``interval`` ago, successful or not, or another runs,
    /// which it waits for.
    ///
    /// Each answer is taken in as it arrives. An idea it asked about and did
    /// not list is no longer public and is forgotten, but for an idea of this
    /// device that "My ideas" knows in review, or not yet known: the server
    /// lists it once it is approved. A request that fails ends the read, with
    /// what it asked about as it was.
    func readFollowed(using client: FeedzzieAPIClient, skipping known: [String] = []) async {
        guard isOn() else { return }
        takeBaselineIfNeeded()
        if let running {
            await running.value
            return
        }
        if let lastRead, lastRead.duration(to: clock()) < Self.interval { return }
        let skipped = Set((known + pending.active().map(\.id)).map { $0.lowercased() })
        let ids = store.ids.filter { !skipped.contains($0.lowercased()) }
        guard !ids.isEmpty else { return }
        let task = Task { await read(ids, using: client) }
        running = task
        await task.value
        running = nil
    }

    /// One read: every batch of `ids` until one fails, then the wait.
    private func read(_ ids: [String], using client: FeedzzieAPIClient) async {
        defer { lastRead = clock() }
        for batch in ids.fzBatches(of: FeedzzieAPIClient.maxIdsPerRead) {
            guard let listed = try? await client.ideas(ids: batch) else { return }
            let listedIDs = Set(listed.map { $0.id.lowercased() })
            let gone = batch.filter { !listedIDs.contains($0.lowercased()) && !awaitsApproval($0) }
            remember(listed)
            for id in gone {
                rows[id.lowercased()] = nil
            }
            store.takeIn(.init(listed: listed, gone: Set(gone)), isVisible: { self.moderation.isVisible($0) })
        }
    }

    /// Whether `id` is an idea of this device that the server does not list
    /// yet: the board shows it in review, or "My ideas" knows it in review,
    /// or not yet how it stands.
    private func awaitsApproval(_ id: String) -> Bool {
        if pending.active().contains(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) {
            return true
        }
        guard let idea = sent.ideas.first(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else {
            return false
        }
        return idea.review == .inReview || idea.review == .unknown
    }

    private func remember(_ listed: [Idea]) {
        for row in listed {
            rows[row.id.lowercased()] = row
        }
    }

    // MARK: - Notifications

    /// The notifications the person can see, newest first, read or not: none
    /// of the ideas this device keeps off the board, none while the feature
    /// is off.
    var notifications: [FZIdeaNotification] {
        guard isOn() else { return [] }
        return FZIdeaUpdates.newestFirst(store.notifications.filter { notification in
            if let row = row(of: notification.ideaID) {
                return moderation.isVisible(row)
            }
            return !moderation.hiddenIdeaIDs.contains(notification.ideaID)
        })
    }

    /// How many of ``notifications`` are unread: the bell's badge and
    /// ``Feedzzie/ideaUpdatesCount()``.
    var unreadCount: Int {
        notifications.filter { !$0.isRead }.count
    }

    /// Forgets the notifications of the ideas by whoever sent `blocked`, once
    /// this device blocks that author: `blocked` itself, the ideas in `known`
    /// and the rows this process read. They leave the list and the count at
    /// once, with no read.
    func forgetNotifications(ofAuthorOf blocked: Idea, among known: [Idea] = []) {
        guard let authorRef = blocked.authorRef, moderation.blockedAuthorRefs.contains(authorRef) else { return }
        let ideas = [blocked] + known + Array(rows.values)
        store.forgetNotifications(of: Set(ideas.filter { $0.authorRef == authorRef }.map(\.id)))
    }

    /// The last row read of `id`, if this process read one.
    func row(of id: String) -> Idea? {
        rows[id.lowercased()]
    }

    /// Marks the notifications `ids` read: the person tapped one or swiped
    /// it as read.
    func markRead(_ ids: Set<String>) {
        guard isOn(), !ids.isEmpty else { return }
        store.markRead(ids)
    }

    /// Marks the notifications `ids` unread again.
    func markUnread(_ ids: Set<String>) {
        guard isOn(), !ids.isEmpty else { return }
        store.markUnread(ids)
    }

    /// Marks every notification the person can see read ("Mark all as
    /// read"), and returns their ids.
    @discardableResult
    func markAllRead() -> [String] {
        let ids = notifications.filter { !$0.isRead }.map(\.id)
        markRead(Set(ids))
        return ids
    }

    // MARK: - Helpers

    /// The status "My ideas" last saw of `idea`: its status on the board, or
    /// open while it awaits review.
    private static func seen(of idea: SentIdea) -> IdeaStatus? {
        if let status = idea.status { return status }
        return idea.review == .inReview ? .open : nil
    }
}
