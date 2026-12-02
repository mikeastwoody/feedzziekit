import Combine
import XCTest
@testable import Feedzzie

/// An app that empties the SDK's suite while it runs, as Hazlo's "Erase all
/// data" does (key by key, through its own `UserDefaults` of the suite), with
/// every store still alive (0.4.1, ``FZSuiteCopy``):
/// - each store reads the suite as emptied, with no relaunch;
/// - the next write (a new update, a read, a follow, a report, a vote) brings
///   back nothing erased;
/// - a write after the erase is kept as before.
@MainActor
final class EraseWhileRunningTests: XCTestCase {

    private static let day = Date(timeIntervalSince1970: 1_795_000_000)

    private func row(_ id: String, _ status: IdeaStatus, author: String? = nil) -> Idea {
        Idea(
            id: id,
            title: "Idea \(id)",
            status: status,
            voteCount: 1,
            commentCount: 0,
            createdAt: Self.day,
            authorRef: author
        )
    }

    /// A new suite of this test's own, and a second `UserDefaults` of it: the
    /// app's, the one that erases.
    private func makeSuite() throws -> (name: String, defaults: UserDefaults) {
        let name = temporarySuiteName()
        return (name, try XCTUnwrap(UserDefaults(suiteName: name)))
    }

    /// Erases the suite `name` key by key, through a `UserDefaults` of the
    /// app's own, as Hazlo's `forgetDeviceRecord` does; fails when it found
    /// nothing to erase, so no test passes on an erase that did nothing.
    private func eraseKeyByKey(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let app = try XCTUnwrap(UserDefaults(suiteName: name), file: file, line: line)
        let keys = (app.persistentDomain(forName: name) ?? [:]).keys
        XCTAssertFalse(keys.isEmpty, "the suite had something to erase", file: file, line: line)
        for key in keys {
            app.removeObject(forKey: key)
        }
        XCTAssertEqual(app.persistentDomain(forName: name)?.isEmpty ?? true, true, file: file, line: line)
    }

    private func decoded<T: Decodable>(_ type: T.Type, _ key: String, in defaults: UserDefaults) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    // MARK: - Notifications

    func testNotificationsErasedWhileRunningStayErasedAfterTheNextWrites() throws {
        let suite = try makeSuite()
        let store = IdeaUpdateStore(defaults: suite.defaults, now: { Self.day })
        store.follow("a", isOwn: false, seen: .open)
        store.follow("b", isOwn: true, seen: .open)
        store.takeIn(.init(listed: [row("a", .shipped), row("b", .planned)]), isVisible: { _ in true })
        let erased = Set(store.notifications.map(\.id))
        XCTAssertEqual(erased.count, 2)
        store.recordBaselineTaken()

        try eraseKeyByKey(suite.name)

        XCTAssertEqual(store.followed, [], "the view follows the erase, with no relaunch")
        XCTAssertEqual(store.notifications, [])
        XCTAssertFalse(store.hasTakenBaseline)

        // The writes that used to save the erased record again.
        store.markRead(erased)
        store.markUnread(erased)
        store.takeIn(.init(listed: [row("a", .shipped), row("b", .shipped)]), isVisible: { _ in true })
        store.unfollowVote("a")
        store.follow("c", isOwn: false, seen: .open)

        XCTAssertEqual(store.ids, ["c"])
        XCTAssertEqual(store.notifications, [])
        let followed = try XCTUnwrap(decoded([FZFollowedIdea].self, IdeaUpdateStore.Key.followed, in: suite.defaults))
        XCTAssertEqual(followed.map(\.id), ["c"], "only what came after the erase")
        XCTAssertEqual(decoded([FZIdeaNotification].self, IdeaUpdateStore.Key.notifications, in: suite.defaults) ?? [], [])

        // A write after the erase works as before.
        store.takeIn(.init(listed: [row("c", .planned)]), isVisible: { _ in true })
        XCTAssertEqual(store.notifications.map(\.ideaID), ["c"])
        let reopened = IdeaUpdateStore(defaults: suite.defaults, now: { Self.day })
        XCTAssertEqual(reopened.ids, ["c"], "the next launch reads it")
        XCTAssertEqual(reopened.notifications.map(\.ideaID), ["c"])
    }

    /// The reader: the count reads 0 at once, the baseline taken again after
    /// the erase follows none of the erased ideas "My ideas" kept, and a
    /// vote after the erase notifies as before.
    func testTheCountReadsZeroAfterTheEraseAndNothingErasedIsFollowedAgain() throws {
        let suite = try makeSuite()
        let sent = SentIdeaStore(defaults: suite.defaults, now: { Self.day })
        let pending = PendingIdeaStore(defaults: suite.defaults, now: { Self.day })
        let moderation = BoardModerationStore(defaults: suite.defaults)
        let store = IdeaUpdateStore(defaults: suite.defaults, now: { Self.day })
        let reader = FZIdeaUpdatesReader(
            store: store, sent: sent, pending: pending, moderation: moderation, isOn: { true }
        )
        let records = FZIdeaRecords(moderation: moderation, sent: sent, pending: pending, updates: reader)
        records.record(PostedIdea(idea: row("mine", .open), pending: false))
        reader.follow(vote: "voted", status: .open)
        reader.takeIn(page: [row("mine", .planned), row("voted", .shipped)])
        XCTAssertEqual(reader.unreadCount, 2)

        try eraseKeyByKey(suite.name)

        XCTAssertEqual(reader.unreadCount, 0, "the bell's count")
        XCTAssertEqual(reader.notifications, [], "the Notifications screen")
        XCTAssertEqual(sent.ideas, [], "My ideas")

        // A board page loads: the baseline is taken again, from nothing.
        reader.takeIn(page: [row("mine", .shipped), row("voted", .shipped)])
        XCTAssertEqual(store.ids, [], "no erased idea is followed again")
        XCTAssertEqual(reader.unreadCount, 0)
        XCTAssertNil(suite.defaults.object(forKey: IdeaUpdateStore.Key.followed))
        XCTAssertNil(suite.defaults.object(forKey: IdeaUpdateStore.Key.notifications))
        XCTAssertNil(suite.defaults.object(forKey: SentIdeaStore.Key.sentIdeas))

        reader.follow(vote: "new", status: .open)
        reader.takeIn(page: [row("new", .inProgress)])
        XCTAssertEqual(reader.notifications.map(\.ideaID), ["new"])
        XCTAssertEqual(reader.unreadCount, 1)
    }

    // MARK: - My ideas and ideas in review

    func testSentIdeasErasedWhileRunningStayErased() throws {
        let suite = try makeSuite()
        let sent = SentIdeaStore(defaults: suite.defaults, now: { Self.day })
        sent.record(row("a", .open), pending: true)
        sent.record(row("b", .open), pending: false)

        try eraseKeyByKey(suite.name)

        XCTAssertEqual(sent.ideas, [])
        sent.update(published: [row("a", .planned), row("b", .planned)])
        sent.update(reviews: ["a": .approved])
        XCTAssertEqual(sent.ideas, [])
        XCTAssertNil(suite.defaults.object(forKey: SentIdeaStore.Key.sentIdeas), "nothing was written back")

        sent.record(row("c", .open), pending: false)
        XCTAssertEqual(sent.ids, ["c"])
        XCTAssertEqual(SentIdeaStore(defaults: suite.defaults).ids, ["c"])
    }

    func testIdeasInReviewErasedWhileRunningStayErased() throws {
        let suite = try makeSuite()
        let pending = PendingIdeaStore(defaults: suite.defaults, now: { Self.day })
        pending.add(row("a", .open))

        try eraseKeyByKey(suite.name)

        XCTAssertEqual(pending.active(), [])
        pending.add(row("b", .open))
        XCTAssertEqual(pending.active().map(\.id), ["b"])
        XCTAssertEqual(PendingIdeaStore(defaults: suite.defaults, now: { Self.day }).active().map(\.id), ["b"])
    }

    // MARK: - What the board keeps off

    func testReportsBlocksOwnIdeasAndRulesErasedWhileRunningStayErased() throws {
        let suite = try makeSuite()
        let moderation = BoardModerationStore(defaults: suite.defaults)
        moderation.hide(row("a", .open))
        moderation.blockAuthor(of: row("b", .open, author: "author-b"))
        moderation.markOwn("mine")
        moderation.acceptRules()
        XCTAssertFalse(moderation.needsRulesAcceptance())

        try eraseKeyByKey(suite.name)

        XCTAssertEqual(moderation.hiddenIdeaIDs, [])
        XCTAssertEqual(moderation.blockedAuthorRefs, [])
        XCTAssertEqual(moderation.ownIdeaIDs, [])
        XCTAssertTrue(moderation.needsRulesAcceptance(), "the form asks for the rules again")
        XCTAssertTrue(moderation.isVisible(row("x", .open, author: "author-b")))

        moderation.hide(row("c", .open))
        moderation.markOwn("other")
        XCTAssertEqual(suite.defaults.stringArray(forKey: "com.feedzzie.sdk.hiddenIdeaIDs"), ["c"])
        XCTAssertEqual(suite.defaults.stringArray(forKey: "com.feedzzie.sdk.ownIdeaIDs"), ["other"])
        XCTAssertNil(suite.defaults.object(forKey: "com.feedzzie.sdk.blockedAuthorRefs"))
        XCTAssertNil(suite.defaults.object(forKey: "com.feedzzie.sdk.acceptedRulesVersion"))

        let reopened = BoardModerationStore(defaults: suite.defaults)
        XCTAssertEqual(reopened.hiddenIdeaIDs, ["c"])
        XCTAssertEqual(reopened.ownIdeaIDs, ["other"])
        XCTAssertTrue(reopened.needsRulesAcceptance())
    }

    /// The views that observe the store still redraw on each change it makes.
    func testTheModerationStoreStillTellsItsViewsOfEachChange() {
        let moderation = BoardModerationStore(defaults: nil)
        var changes = 0
        let watch = moderation.objectWillChange.sink { changes += 1 }
        defer { watch.cancel() }

        moderation.hide(row("a", .open))
        moderation.showHiddenIdeas()

        XCTAssertEqual(changes, 3, "one for the report, two for showing hidden ideas")
    }

    // MARK: - Votes and ideas not yet sent

    func testUnsentWritesErasedWhileRunningAreNeitherSentNorWrittenBack() throws {
        let suite = try makeSuite()
        let unsent = UnsentWritesStore(defaults: suite.defaults, now: { Self.day })
        unsent.saveVote(ideaID: "a", voted: true)
        unsent.saveIdea(key: "key-1", title: "An idea", description: nil, email: "person@example.com")
        var published: [[String]] = []
        let watch = unsent.ideasChanges.sink { published.append($0.map(\.key)) }
        defer { watch.cancel() }

        try eraseKeyByKey(suite.name)

        XCTAssertNil(unsent.vote(for: "a"))
        XCTAssertEqual(unsent.ideasNewestFirst, [])
        XCTAssertFalse(unsent.hasWritesToSend(), "nothing erased is sent again")

        unsent.saveVote(ideaID: "b", voted: false)
        XCTAssertEqual(
            decoded([FZUnsentVote].self, UnsentWritesStore.Key.votes, in: suite.defaults)?.map(\.ideaID), ["b"]
        )
        XCTAssertNil(suite.defaults.object(forKey: UnsentWritesStore.Key.ideas), "the erased idea stays erased")

        unsent.saveIdea(key: "key-2", title: "Another", description: nil, email: nil)
        XCTAssertEqual(unsent.ideasNewestFirst.map(\.key), ["key-2"])
        XCTAssertEqual(published.last, ["key-2"], "My ideas follows the store's changes")
        XCTAssertFalse(published.joined().contains("key-1"), "and never sees the erased idea again")
        let reopened = UnsentWritesStore(defaults: suite.defaults, now: { Self.day })
        XCTAssertEqual(reopened.ideasNewestFirst.map(\.key), ["key-2"])
        XCTAssertEqual(reopened.vote(for: "b")?.voted, false)
    }

    // MARK: - The copy itself

    /// A value set and not written stays until the suite changes under it;
    /// with no suite it lives only in memory.
    func testTheCopyKeepsWhatItSetUntilTheSuiteChanges() throws {
        let suite = try makeSuite()
        let copy = FZSuiteCopy<Set<String>>(strings: "com.feedzzie.test.copy", in: suite.defaults)
        copy.value = ["a"]
        XCTAssertEqual(copy.value, ["a"], "set, not written yet")
        copy.write()
        XCTAssertEqual(suite.defaults.stringArray(forKey: "com.feedzzie.test.copy"), ["a"])

        try XCTUnwrap(UserDefaults(suiteName: suite.name)).set(["b", "c"], forKey: "com.feedzzie.test.copy")
        XCTAssertEqual(copy.value, ["b", "c"], "another writer's value is read")

        let memory = FZSuiteCopy<Set<String>>(strings: "com.feedzzie.test.copy", in: nil)
        memory.value = ["x"]
        memory.write()
        XCTAssertEqual(memory.value, ["x"])
    }
}
