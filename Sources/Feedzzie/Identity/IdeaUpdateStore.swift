import Foundation

/// The ideas this device follows for "Notifications", with the last status it
/// knows of each (``FZFollowedIdea``), and the notifications their changes
/// brought (``FZIdeaNotification``): one per change, with a copy of the idea's
/// title, read or unread.
///
/// It lives in the SDK's own `UserDefaults` suite (`com.feedzzie.sdk`) under
/// fully qualified keys, as the SDK's other records do, and only on this
/// device: nothing in it is sent anywhere. Asking the server how the ideas
/// stand sends only their ids, on the same read the board and "My ideas"
/// already use. A host that empties the suite empties it too, even while
/// the app runs (``FZSuiteCopy``): the next read finds it empty, and no
/// write brings back what it erased.
///
/// A notification stays unread until the person reads it; read, it goes 30
/// days later (``FZIdeaUpdates/readLifetime``).
///
/// Test-injectable: pass an isolated suite, or `nil` to keep everything in
/// memory, and a clock.
@MainActor
final class IdeaUpdateStore {
    /// The store the SDK's views use.
    static let shared = IdeaUpdateStore()

    /// How many ideas it follows at most, the newest followed: 200. Past
    /// that, the ideas followed longest ago go first.
    static let capacity = 200

    /// How many notifications it keeps at most: 200. Past that, the oldest
    /// read ones go first, then the oldest unread.
    static let notificationCapacity = 200

    /// Fully qualified keys.
    enum Key {
        /// `[FZFollowedIdea]` as JSON.
        static let followed = "com.feedzzie.sdk.ideaUpdates"
        /// `[FZIdeaNotification]` as JSON, newest first.
        static let notifications = "com.feedzzie.sdk.ideaUpdates.notifications"
        /// Whether the record took, once, the ideas "My ideas" kept
        /// (``hasTakenBaseline``).
        static let baseline = "com.feedzzie.sdk.ideaUpdates.baseline"
    }

    /// Every idea followed, newest followed first.
    private(set) var followed: [FZFollowedIdea] {
        get { followedCopy.value }
        set { followedCopy.value = newValue }
    }

    /// Every notification kept, newest first.
    private(set) var notifications: [FZIdeaNotification] {
        get { notificationsCopy.value }
        set { notificationsCopy.value = newValue }
    }

    private let followedCopy: FZSuiteCopy<[FZFollowedIdea]>
    private let notificationsCopy: FZSuiteCopy<[FZIdeaNotification]>
    private let defaults: UserDefaults?
    private let now: () -> Date

    /// - Parameters:
    ///   - defaults: the backing store. Defaults to the SDK's suite
    ///     (`com.feedzzie.sdk`); `nil` keeps everything in memory.
    ///   - now: the clock that dates when an idea is followed, when a change
    ///     is found and when a notification is read.
    init(
        defaults: UserDefaults? = SubscriptionStore.defaultSuite(),
        now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.now = now
        followedCopy = FZSuiteCopy(list: Key.followed, in: defaults)
        notificationsCopy = FZSuiteCopy(list: Key.notifications, in: defaults)
        let stored = notifications
        notifications = FZIdeaUpdates.pruned(notifications, now: now(), capacity: Self.notificationCapacity)
        if notifications != stored {
            writeNotifications()
        }
    }

    // MARK: - Following

    /// Whether this device follows `id`.
    func follows(_ id: String) -> Bool {
        index(of: id) != nil
    }

    /// Follows `id`, with `seen` as the status the person saw: the start its
    /// next change is compared with. Following an idea already followed
    /// keeps what it had; it only becomes this device's own when `isOwn`.
    func follow(_ id: String, isOwn: Bool, seen: IdeaStatus?) {
        if let index = index(of: id) {
            guard isOwn, !followed[index].isOwn else { return }
            followed[index].isOwn = true
            writeFollowed()
            return
        }
        followed.insert(FZFollowedIdea(id: id, isOwn: isOwn, seen: seen, followedAt: now()), at: 0)
        writeFollowed()
    }

    /// Stops following `id` because the person took their vote back; an
    /// idea this device sent stays followed. Its notifications stay.
    func unfollowVote(_ id: String) {
        guard let index = index(of: id), !followed[index].isOwn else { return }
        followed.remove(at: index)
        writeFollowed()
    }

    /// The ids to ask the server about, newest followed first.
    var ids: [String] {
        followed.map(\.id)
    }

    // MARK: - What the server says

    /// Takes in what one successful read said
    /// (``FZIdeaUpdates/takeIn(_:into:isVisible:now:)``): the changes it
    /// found are new unread notifications, the titles of the ideas it listed
    /// are refreshed, the ideas it no longer lists are forgotten, with their
    /// notifications, and the notifications of the ideas it lists that
    /// `isVisible` keeps off are forgotten.
    func takeIn(_ reading: FZIdeaUpdates.Reading, isVisible: (Idea) -> Bool) {
        let date = now()
        let next = FZIdeaUpdates.takeIn(reading, into: followed, isVisible: isVisible, now: date)
        if next.followed != followed {
            followed = next.followed
            writeFollowed()
        }
        let keptOff = reading.listed.filter { !isVisible($0) }.map(\.id)
        var notes = FZIdeaUpdates.refreshing(notifications, listed: reading.listed, gone: reading.gone.union(keptOff))
        notes = FZIdeaUpdates.adding(next.found, to: notes)
        setNotifications(FZIdeaUpdates.pruned(notes, now: date, capacity: Self.notificationCapacity))
    }

    // MARK: - Read and unread

    /// Marks the notifications `ids` read.
    func markRead(_ ids: Set<String>) {
        setNotifications(FZIdeaUpdates.marking(ids, readAt: now(), in: notifications))
    }

    /// Marks the notifications `ids` unread again.
    func markUnread(_ ids: Set<String>) {
        setNotifications(FZIdeaUpdates.markingUnread(ids, in: notifications))
    }

    /// Forgets the notifications of the ideas `ideaIDs`.
    func forgetNotifications(of ideaIDs: Set<String>) {
        guard !ideaIDs.isEmpty else { return }
        setNotifications(FZIdeaUpdates.refreshing(notifications, listed: [], gone: ideaIDs))
    }

    // MARK: - What this device knew before this record

    /// Whether this record took, once, the ideas this device sent before it
    /// kept it, as "My ideas" kept them (``SentIdeaStore``), each from the
    /// status "My ideas" last saw. Votes cast before it need no such step:
    /// the board takes each one in, with no notification, the first time the
    /// server says the person voted on it (`POST /api/widget/votes/batch`).
    var hasTakenBaseline: Bool {
        defaults?.bool(forKey: Key.baseline) ?? baselineTakenInMemory
    }

    /// Records that the ideas sent before this record have been taken.
    func recordBaselineTaken() {
        baselineTakenInMemory = true
        defaults?.set(true, forKey: Key.baseline)
    }

    private var baselineTakenInMemory = false

    // MARK: - Storage

    private func index(of id: String) -> Int? {
        followed.firstIndex { $0.id.caseInsensitiveCompare(id) == .orderedSame }
    }

    private func setNotifications(_ next: [FZIdeaNotification]) {
        guard next != notifications else { return }
        notifications = next
        writeNotifications()
    }

    private func writeFollowed() {
        if followed.count > Self.capacity {
            let kept = followed.enumerated()
                .sorted { a, b in
                    a.element.followedAt != b.element.followedAt
                        ? a.element.followedAt > b.element.followedAt
                        : a.offset < b.offset
                }
                .prefix(Self.capacity)
                .map(\.offset)
            let keep = Set(kept)
            followed = followed.enumerated().filter { keep.contains($0.offset) }.map(\.element)
        }
        followedCopy.write()
    }

    private func writeNotifications() {
        notificationsCopy.write()
    }
}
