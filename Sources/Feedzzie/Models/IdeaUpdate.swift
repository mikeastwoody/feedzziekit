import Foundation

/// An idea this device follows for its notifications: one the person sent
/// from here or voted on, with the last status this device knows of it, the
/// start its next change is compared with.
///
/// Only what the comparison needs is kept: the idea's id, its status, and
/// whether the person sent it. Each change found is a notification of its
/// own (``FZIdeaNotification``).
struct FZFollowedIdea: Codable, Sendable, Hashable {
    let id: String
    /// Whether this device sent it; otherwise the person voted on it.
    var isOwn: Bool
    /// The last status this device knows, or `nil` when it does not know it
    /// yet (a vote sent again from this device, which keeps only the idea's
    /// id): the first status a read lists is then taken in with no
    /// notification.
    var seen: IdeaStatus?
    /// When this device started following it: past the store's capacity, the
    /// oldest go first.
    var followedAt: Date

    init(id: String, isOwn: Bool, seen: IdeaStatus?, followedAt: Date) {
        self.id = id
        self.isOwn = isOwn
        self.seen = seen
        self.followedAt = followedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, isOwn, seen, followedAt
    }

    /// Tolerant past the id, as the SDK's other records are: a field that
    /// does not read takes the value that notifies nothing.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        isOwn = container.value(.isOwn, or: false)
        seen = try? container.decodeIfPresent(IdeaStatus.self, forKey: .seen)
        followedAt = container.value(.followedAt, or: .distantPast)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(isOwn, forKey: .isOwn)
        try container.encodeIfPresent(seen, forKey: .seen)
        try container.encode(followedAt, forKey: .followedAt)
    }
}

/// One change of an idea the person follows, in "Notifications": the idea,
/// the status it moved to, when this device found it, whether the person
/// sent it, a copy of its title so the row paints with no network, and
/// whether it was read.
///
/// It stays unread until the person taps it, swipes it as read or marks all
/// as read; opening the screen marks nothing (decision N3). Read, it is kept
/// on the device for 30 days (N5).
struct FZIdeaNotification: Codable, Sendable, Hashable, Identifiable {
    /// The idea, the status and the moment: unique on this device.
    let id: String
    let ideaID: String
    /// The status the idea moved to: the news, shown with the idea's own
    /// label (N6).
    let status: IdeaStatus
    /// Whether this device sent the idea ("Your idea"); otherwise the person
    /// voted on it ("You voted").
    let isOwn: Bool
    /// When this device found the change.
    let date: Date
    /// The idea's title as the last read listed it.
    var title: String
    /// When the person read it, or `nil` while it is unread.
    var readAt: Date?

    var isRead: Bool { readAt != nil }

    init(ideaID: String, status: IdeaStatus, isOwn: Bool, date: Date, title: String, readAt: Date? = nil) {
        id = Self.id(ideaID: ideaID, status: status, date: date)
        self.ideaID = ideaID
        self.status = status
        self.isOwn = isOwn
        self.date = date
        self.title = title
        self.readAt = readAt
    }

    /// The id of the change of `ideaID` to `status` found at `date`.
    static func id(ideaID: String, status: IdeaStatus, date: Date) -> String {
        "\(ideaID.lowercased())|\(status.rawValue)|\(Int64((date.timeIntervalSince1970 * 1000).rounded()))"
    }

    private enum CodingKeys: String, CodingKey {
        case id, ideaID, status, isOwn, date, title, readAt
    }

    /// Tolerant past the idea, its status, its date and its title: a field
    /// that does not read takes the value that shows least.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let ideaID = try container.decode(String.self, forKey: .ideaID)
        let status = try container.decode(IdeaStatus.self, forKey: .status)
        let date = try container.decode(Date.self, forKey: .date)
        self.ideaID = ideaID
        self.status = status
        self.date = date
        title = try container.decode(String.self, forKey: .title)
        isOwn = container.value(.isOwn, or: false)
        readAt = try? container.decodeIfPresent(Date.self, forKey: .readAt)
        id = container.value(.id, or: Self.id(ideaID: ideaID, status: status, date: date))
    }
}

/// Which change of an idea's status is news for the person who follows it
/// (decision 1C): moving forward on the board's
/// way to shipping for every idea followed, and being closed or found
/// unlikely to build for the ideas this device sent.
enum FZIdeaUpdateRule {
    /// Where `status` stands on the way to shipping: 0 for its start, 1 for
    /// planned, 2 for in progress, 3 for shipped; `nil` off the way.
    private static func step(_ status: IdeaStatus) -> Int? {
        switch status {
        case .open, .underConsideration: return 0
        case .planned: return 1
        case .inProgress: return 2
        case .shipped: return 3
        case .closed, .unlikelyToBuild, .unknown: return nil
        }
    }

    /// Whether the idea is declined: closed or unlikely to build.
    private static func isDeclined(_ status: IdeaStatus) -> Bool {
        status == .closed || status == .unlikelyToBuild
    }

    /// Whether moving from `seen` (`nil`: never seen) to `status` is news.
    ///
    /// Reaching planned, in progress or shipped from a status before it is
    /// news. Open and under consideration are the start of the way; a status
    /// off it (closed, unlikely to build, one this SDK does not know) counts
    /// as the start too, so an idea taken up again is news. Becoming closed
    /// or unlikely to build is news only when `isOwn`.
    static func counts(from seen: IdeaStatus?, to status: IdeaStatus, isOwn: Bool) -> Bool {
        if let target = step(status) {
            let start = seen.flatMap(step) ?? 0
            return target > 0 && target > start
        }
        guard isDeclined(status), !(seen.map(isDeclined) ?? false) else { return false }
        return isOwn
    }
}

/// The computation of the notifications, apart from any store or network, so
/// each rule is tested on its own.
enum FZIdeaUpdates {
    /// How long a read notification stays on the device: 30 days from when
    /// it was read (decision N5).
    static let readLifetime: TimeInterval = 30 * 24 * 60 * 60

    /// What one successful read said of the ideas followed: the rows it
    /// listed, and the ids it was asked about and did not list, which are not
    /// public any more. A read that failed is never a reading: it changes
    /// nothing.
    struct Reading: Sendable {
        /// Public rows, each with its status now.
        var listed: [Idea]
        /// Ids asked about by that read that it did not list.
        var gone: Set<String>

        init(listed: [Idea], gone: Set<String> = []) {
            self.listed = listed
            self.gone = Set(gone.map { $0.lowercased() })
        }
    }

    /// The ideas `followed` after taking in `reading`, and the changes it
    /// found, one notification each, dated `now`.
    ///
    /// - An idea listed with a status that counts as news against the last
    ///   one this device knows (``FZIdeaUpdateRule``) brings a notification.
    /// - Whatever it lists, the listed status becomes the one known: the
    ///   start for the next change, so moving back, or to a status that is
    ///   not news, notifies nothing.
    /// - An idea `isVisible` says the board keeps off (reported, or by a
    ///   blocked author) never notifies: its status is taken in all the same.
    /// - An idea with no status known yet takes the listed one, with no
    ///   notification.
    /// - An idea in ``Reading/gone`` is forgotten.
    /// - An idea the reading does not mention stays as it was.
    static func takeIn(
        _ reading: Reading,
        into followed: [FZFollowedIdea],
        isVisible: (Idea) -> Bool,
        now: Date
    ) -> (followed: [FZFollowedIdea], found: [FZIdeaNotification]) {
        let listed = Dictionary(reading.listed.map { ($0.id.lowercased(), $0) }) { first, _ in first }
        var found: [FZIdeaNotification] = []
        let next = followed.compactMap { idea -> FZFollowedIdea? in
            let key = idea.id.lowercased()
            guard let row = listed[key] else {
                return reading.gone.contains(key) ? nil : idea
            }
            var idea = idea
            if isVisible(row), let seen = idea.seen, FZIdeaUpdateRule.counts(from: seen, to: row.status, isOwn: idea.isOwn) {
                found.append(FZIdeaNotification(ideaID: idea.id, status: row.status, isOwn: idea.isOwn, date: now, title: row.title))
            }
            idea.seen = row.status
            return idea
        }
        return (next, found)
    }

    /// `notifications` with `found` on top, but a change already waiting
    /// unread for the same idea and status, which stays as it was.
    static func adding(_ found: [FZIdeaNotification], to notifications: [FZIdeaNotification]) -> [FZIdeaNotification] {
        var waiting = Set(notifications.filter { !$0.isRead }.map { Self.change(of: $0) })
        var ids = Set(notifications.map(\.id))
        var added: [FZIdeaNotification] = []
        for notification in found {
            let change = Self.change(of: notification)
            guard !waiting.contains(change), !ids.contains(notification.id) else { continue }
            waiting.insert(change)
            ids.insert(notification.id)
            added.append(notification)
        }
        return added + notifications
    }

    /// `notifications` with the titles of the ideas `listed` names as it
    /// names them, and without those of the ideas in `gone`.
    static func refreshing(
        _ notifications: [FZIdeaNotification],
        listed: [Idea],
        gone: Set<String>
    ) -> [FZIdeaNotification] {
        let titles = Dictionary(listed.map { ($0.id.lowercased(), $0.title) }) { first, _ in first }
        let gone = Set(gone.map { $0.lowercased() })
        return notifications.compactMap { notification in
            let key = notification.ideaID.lowercased()
            guard !gone.contains(key) else { return nil }
            guard let title = titles[key], title != notification.title else { return notification }
            var refreshed = notification
            refreshed.title = title
            return refreshed
        }
    }

    /// `notifications` with those in `ids` read at `now`: those read already
    /// keep their date.
    static func marking(_ ids: Set<String>, readAt now: Date, in notifications: [FZIdeaNotification]) -> [FZIdeaNotification] {
        notifications.map { notification in
            guard ids.contains(notification.id), notification.readAt == nil else { return notification }
            var read = notification
            read.readAt = now
            return read
        }
    }

    /// `notifications` with those in `ids` unread again.
    static func markingUnread(_ ids: Set<String>, in notifications: [FZIdeaNotification]) -> [FZIdeaNotification] {
        notifications.map { notification in
            guard ids.contains(notification.id), notification.readAt != nil else { return notification }
            var unread = notification
            unread.readAt = nil
            return unread
        }
    }

    /// `notifications` without those read more than ``readLifetime`` before
    /// `now`, and, past `capacity`, without the oldest: the read ones first.
    /// Unread ones stay until they are read.
    static func pruned(_ notifications: [FZIdeaNotification], now: Date, capacity: Int) -> [FZIdeaNotification] {
        let kept = notifications.filter { notification in
            guard let readAt = notification.readAt else { return true }
            return now.timeIntervalSince(readAt) < readLifetime
        }
        guard kept.count > capacity else { return kept }
        let keep = Set(
            kept.enumerated()
                .sorted { a, b in
                    if a.element.isRead != b.element.isRead { return !a.element.isRead }
                    if a.element.date != b.element.date { return a.element.date > b.element.date }
                    return a.offset < b.offset
                }
                .prefix(capacity)
                .map(\.offset)
        )
        return kept.enumerated().filter { keep.contains($0.offset) }.map(\.element)
    }

    /// The notifications newest first; those found at the same moment keep
    /// their order.
    static func newestFirst(_ notifications: [FZIdeaNotification]) -> [FZIdeaNotification] {
        notifications.enumerated()
            .sorted { a, b in
                a.element.date != b.element.date ? a.element.date > b.element.date : a.offset < b.offset
            }
            .map(\.element)
    }

    private struct Change: Hashable {
        let idea: String
        let status: String
    }

    private static func change(of notification: FZIdeaNotification) -> Change {
        Change(idea: notification.ideaID.lowercased(), status: notification.status.rawValue)
    }
}
