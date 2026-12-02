import XCTest
@testable import Feedzzie

/// "Notifications" without a board or a network: which change of status is
/// news (``FZIdeaUpdateRule``), what a successful read does to the ideas
/// followed and which notifications it brings (``FZIdeaUpdates``), read and
/// unread, the 30 days a read one stays, and the record on the device
/// (``IdeaUpdateStore``).
@MainActor
final class IdeaUpdateStoreTests: XCTestCase {

    private static let day = Date(timeIntervalSince1970: 1_795_000_000)
    private static let dayLength: TimeInterval = 24 * 60 * 60

    private func row(_ id: String, _ status: IdeaStatus, title: String? = nil, author: String? = nil) -> Idea {
        Idea(
            id: id,
            title: title ?? "Idea \(id)",
            status: status,
            voteCount: 1,
            commentCount: 0,
            createdAt: Self.day,
            authorRef: author
        )
    }

    private func followed(_ id: String, seen: IdeaStatus?, isOwn: Bool = false) -> FZFollowedIdea {
        FZFollowedIdea(id: id, isOwn: isOwn, seen: seen, followedAt: Self.day)
    }

    private func note(
        _ id: String,
        _ status: IdeaStatus,
        at date: Date = day,
        isOwn: Bool = false,
        readAt: Date? = nil
    ) -> FZIdeaNotification {
        FZIdeaNotification(ideaID: id, status: status, isOwn: isOwn, date: date, title: "Idea \(id)", readAt: readAt)
    }

    /// "id:status" of each notification, in order.
    private func changes(_ notifications: [FZIdeaNotification]) -> [String] {
        notifications.map { "\($0.ideaID):\($0.status.rawValue)" }
    }

    // MARK: - Which change is news

    func testMovingForwardToPlannedInProgressOrShippedIsNews() {
        XCTAssertTrue(FZIdeaUpdateRule.counts(from: .open, to: .planned, isOwn: false))
        XCTAssertTrue(FZIdeaUpdateRule.counts(from: .underConsideration, to: .planned, isOwn: false))
        XCTAssertTrue(FZIdeaUpdateRule.counts(from: .planned, to: .inProgress, isOwn: false))
        XCTAssertTrue(FZIdeaUpdateRule.counts(from: .inProgress, to: .shipped, isOwn: false))
        XCTAssertTrue(FZIdeaUpdateRule.counts(from: .open, to: .shipped, isOwn: true))
    }

    func testStayingMovingBackOrToTheStartIsNotNews() {
        XCTAssertFalse(FZIdeaUpdateRule.counts(from: .planned, to: .planned, isOwn: true))
        XCTAssertFalse(FZIdeaUpdateRule.counts(from: .shipped, to: .inProgress, isOwn: true))
        XCTAssertFalse(FZIdeaUpdateRule.counts(from: .planned, to: .open, isOwn: true))
        XCTAssertFalse(FZIdeaUpdateRule.counts(from: .open, to: .underConsideration, isOwn: true))
        XCTAssertFalse(FZIdeaUpdateRule.counts(from: .open, to: .unknown("archived"), isOwn: true))
    }

    func testAnIdeaTakenUpAgainIsNews() {
        XCTAssertTrue(FZIdeaUpdateRule.counts(from: .closed, to: .planned, isOwn: false))
        XCTAssertTrue(FZIdeaUpdateRule.counts(from: .unlikelyToBuild, to: .inProgress, isOwn: true))
    }

    func testANeverSeenIdeaCountsFromTheStart() {
        XCTAssertTrue(FZIdeaUpdateRule.counts(from: nil, to: .planned, isOwn: false))
        XCTAssertFalse(FZIdeaUpdateRule.counts(from: nil, to: .open, isOwn: false))
    }

    /// Decision 1C: closed or unlikely to build is news only for an idea
    /// this device sent; from one to the other is not.
    func testADeclinedIdeaIsNewsOnlyWhenThisDeviceSentIt() {
        XCTAssertTrue(FZIdeaUpdateRule.counts(from: .open, to: .closed, isOwn: true))
        XCTAssertTrue(FZIdeaUpdateRule.counts(from: .planned, to: .unlikelyToBuild, isOwn: true))
        XCTAssertFalse(FZIdeaUpdateRule.counts(from: .open, to: .closed, isOwn: false))
        XCTAssertFalse(FZIdeaUpdateRule.counts(from: .open, to: .unlikelyToBuild, isOwn: false))
        XCTAssertFalse(FZIdeaUpdateRule.counts(from: .closed, to: .unlikelyToBuild, isOwn: true))
    }

    // MARK: - What a read finds

    func testAReadThatMovesAnIdeaForwardBringsAnUnreadNotificationDatedNow() {
        let result = FZIdeaUpdates.takeIn(
            .init(listed: [row("a", .planned, title: "Dark mode")]),
            into: [followed("a", seen: .open, isOwn: true)],
            isVisible: { _ in true },
            now: Self.day
        )
        XCTAssertEqual(result.followed, [followed("a", seen: .planned, isOwn: true)], "the listed status is the start of the next change")
        let found = try? XCTUnwrap(result.found.first)
        XCTAssertEqual(result.found.count, 1)
        XCTAssertEqual(found?.ideaID, "a")
        XCTAssertEqual(found?.status, .planned)
        XCTAssertEqual(found?.isOwn, true)
        XCTAssertEqual(found?.date, Self.day)
        XCTAssertEqual(found?.title, "Dark mode", "a copy of the title, to paint with no network")
        XCTAssertEqual(found?.isRead, false)
    }

    /// One notification per change: each step forward brings its own.
    func testEachStepForwardIsANotificationOfItsOwn() {
        var list = [followed("a", seen: .open)]
        var notes: [FZIdeaNotification] = []
        for (offset, status) in [IdeaStatus.planned, .inProgress, .shipped].enumerated() {
            let date = Self.day.addingTimeInterval(TimeInterval(offset) * Self.dayLength)
            let result = FZIdeaUpdates.takeIn(.init(listed: [row("a", status)]), into: list, isVisible: { _ in true }, now: date)
            list = result.followed
            notes = FZIdeaUpdates.adding(result.found, to: notes)
        }
        XCTAssertEqual(changes(notes), ["a:shipped", "a:in_progress", "a:planned"], "newest first")
        XCTAssertEqual(Set(notes.map(\.id)).count, 3)
    }

    func testTheSameReadTwiceBringsNothingNew() {
        let first = FZIdeaUpdates.takeIn(.init(listed: [row("a", .shipped)]), into: [followed("a", seen: .open)], isVisible: { _ in true }, now: Self.day)
        let again = FZIdeaUpdates.takeIn(.init(listed: [row("a", .shipped)]), into: first.followed, isVisible: { _ in true }, now: Self.day.addingTimeInterval(60))
        XCTAssertEqual(first.found.count, 1)
        XCTAssertTrue(again.found.isEmpty)
    }

    func testAnIdeaMovingBackBringsNothingAndStartsThere() {
        let back = FZIdeaUpdates.takeIn(.init(listed: [row("a", .open)]), into: [followed("a", seen: .planned)], isVisible: { _ in true }, now: Self.day)
        XCTAssertTrue(back.found.isEmpty)
        XCTAssertEqual(back.followed.first?.seen, .open)
        let forward = FZIdeaUpdates.takeIn(.init(listed: [row("a", .planned)]), into: back.followed, isVisible: { _ in true }, now: Self.day)
        XCTAssertEqual(changes(forward.found), ["a:planned"], "moving forward again is news again")
    }

    func testAnIdeaTheBoardKeepsOffNeverNotifies() {
        let result = FZIdeaUpdates.takeIn(
            .init(listed: [row("a", .shipped, author: "blocked")]),
            into: [followed("a", seen: .open)],
            isVisible: { $0.authorRef != "blocked" },
            now: Self.day
        )
        XCTAssertTrue(result.found.isEmpty)
        XCTAssertEqual(result.followed.first?.seen, .shipped, "its status is taken in all the same")
    }

    func testAnIdeaWithNoStatusKnownYetTakesTheFirstOneWithNoNotification() {
        let result = FZIdeaUpdates.takeIn(.init(listed: [row("a", .shipped)]), into: [followed("a", seen: nil)], isVisible: { _ in true }, now: Self.day)
        XCTAssertTrue(result.found.isEmpty)
        XCTAssertEqual(result.followed.first?.seen, .shipped)
    }

    func testAnIdeaTheReadAskedAboutAndDidNotListIsForgottenWithItsNotifications() {
        let result = FZIdeaUpdates.takeIn(.init(listed: [], gone: ["A"]), into: [followed("a", seen: .open), followed("b", seen: .open)], isVisible: { _ in true }, now: Self.day)
        XCTAssertEqual(result.followed.map(\.id), ["b"])
        let notes = FZIdeaUpdates.refreshing([note("a", .planned), note("b", .planned)], listed: [], gone: ["A"])
        XCTAssertEqual(changes(notes), ["b:planned"], "decision 7A: an idea the person can no longer see does not show")
    }

    func testAnIdeaTheReadDoesNotMentionStaysAsItWas() {
        let list = [followed("a", seen: .planned)]
        let result = FZIdeaUpdates.takeIn(.init(listed: [row("b", .shipped)]), into: list, isVisible: { _ in true }, now: Self.day)
        XCTAssertEqual(result.followed, list)
        XCTAssertTrue(result.found.isEmpty)
    }

    func testIdsCompareWithoutCase() {
        let result = FZIdeaUpdates.takeIn(.init(listed: [row("ABC", .planned)]), into: [followed("abc", seen: .open)], isVisible: { _ in true }, now: Self.day)
        XCTAssertEqual(result.found.count, 1)
    }

    func testAReadRefreshesTheTitlesOfTheIdeasItLists() {
        let notes = FZIdeaUpdates.refreshing([note("a", .planned), note("b", .planned)], listed: [row("A", .planned, title: "Renamed")], gone: [])
        XCTAssertEqual(notes.map(\.title), ["Renamed", "Idea b"])
    }

    /// A change already waiting unread for the same idea and status is not
    /// added twice; once read, the same change found again is new.
    func testTheSameChangeWaitingUnreadIsNotAddedTwice() {
        let waiting = [note("a", .planned)]
        let again = note("a", .planned, at: Self.day.addingTimeInterval(60))
        XCTAssertEqual(FZIdeaUpdates.adding([again], to: waiting), waiting)

        let read = [note("a", .planned, readAt: Self.day)]
        XCTAssertEqual(FZIdeaUpdates.adding([again], to: read).count, 2)
    }

    func testNewestFirstKeepsTheOrderOfATie() {
        let list = [
            note("old", .planned, at: Self.day),
            note("tie1", .planned, at: Self.day.addingTimeInterval(60)),
            note("new", .planned, at: Self.day.addingTimeInterval(120)),
            note("tie2", .planned, at: Self.day.addingTimeInterval(60)),
        ]
        XCTAssertEqual(FZIdeaUpdates.newestFirst(list).map(\.ideaID), ["new", "tie1", "tie2", "old"])
    }

    // MARK: - Read and unread

    /// Decision N3: unread until read; marking read dates it, marking unread
    /// again clears the date, and an id it does not name stays as it was.
    func testReadAndUnread() {
        let list = [note("a", .planned), note("b", .shipped)]
        let read = FZIdeaUpdates.marking([list[0].id], readAt: Self.day, in: list)
        XCTAssertEqual(read.map(\.isRead), [true, false])
        XCTAssertEqual(read[0].readAt, Self.day)

        let later = Self.day.addingTimeInterval(3600)
        XCTAssertEqual(FZIdeaUpdates.marking([list[0].id], readAt: later, in: read)[0].readAt, Self.day, "read already: it keeps its date")

        let unread = FZIdeaUpdates.markingUnread([list[0].id], in: read)
        XCTAssertEqual(unread.map(\.isRead), [false, false])
        XCTAssertEqual(unread, list)
    }

    func testMarkingAllReadOnTheStore() {
        let store = IdeaUpdateStore(defaults: nil, now: { Self.day })
        store.follow("a", isOwn: false, seen: .open)
        store.follow("b", isOwn: true, seen: .open)
        store.takeIn(.init(listed: [row("a", .planned), row("b", .closed)]), isVisible: { _ in true })
        XCTAssertEqual(store.notifications.filter { !$0.isRead }.count, 2)

        store.markRead(Set(store.notifications.map(\.id)))
        XCTAssertTrue(store.notifications.allSatisfy(\.isRead))
        XCTAssertEqual(store.notifications.count, 2, "read ones stay, in Earlier")
    }

    // MARK: - Thirty days

    /// Decision N5: a read notification goes 30 days after it was read; an
    /// unread one stays, however old.
    func testAReadNotificationGoesThirtyDaysAfterItWasRead() {
        let now = Self.day.addingTimeInterval(60 * Self.dayLength)
        let list = [
            note("unread", .planned, at: Self.day),
            note("readLongAgo", .planned, readAt: now.addingTimeInterval(-30 * Self.dayLength)),
            note("readRecently", .planned, readAt: now.addingTimeInterval(-29 * Self.dayLength)),
        ]
        XCTAssertEqual(FZIdeaUpdates.pruned(list, now: now, capacity: 200).map(\.ideaID), ["unread", "readRecently"])
    }

    func testTheStoreDropsExpiredOnesOnLoadingAndAfterAChange() throws {
        let suite = temporarySuiteName()
        var clock = Self.day
        let store = IdeaUpdateStore(defaults: UserDefaults(suiteName: suite), now: { clock })
        store.follow("a", isOwn: false, seen: .open)
        store.follow("b", isOwn: false, seen: .open)
        store.takeIn(.init(listed: [row("a", .planned), row("b", .planned)]), isVisible: { _ in true })
        let a = try XCTUnwrap(store.notifications.first { $0.ideaID == "a" })
        store.markRead([a.id])

        clock = Self.day.addingTimeInterval(29 * Self.dayLength)
        XCTAssertEqual(IdeaUpdateStore(defaults: UserDefaults(suiteName: suite), now: { clock }).notifications.count, 2)

        clock = Self.day.addingTimeInterval(30 * Self.dayLength)
        let reopened = IdeaUpdateStore(defaults: UserDefaults(suiteName: suite), now: { clock })
        XCTAssertEqual(changes(reopened.notifications), ["b:planned"], "the read one went; the unread one stays")
        XCTAssertEqual(changes(IdeaUpdateStore(defaults: UserDefaults(suiteName: suite), now: { clock }).notifications), ["b:planned"], "and it is written")
    }

    func testPastItsCapacityTheOldestReadGoFirst() {
        let list = [
            note("newUnread", .planned, at: Self.day.addingTimeInterval(300)),
            note("oldUnread", .planned, at: Self.day),
            note("newRead", .planned, at: Self.day.addingTimeInterval(200), readAt: Self.day.addingTimeInterval(400)),
            note("oldRead", .planned, at: Self.day.addingTimeInterval(100), readAt: Self.day.addingTimeInterval(400)),
        ]
        XCTAssertEqual(FZIdeaUpdates.pruned(list, now: Self.day.addingTimeInterval(500), capacity: 3).map(\.ideaID), ["newUnread", "oldUnread", "newRead"])
        XCTAssertEqual(FZIdeaUpdates.pruned(list, now: Self.day.addingTimeInterval(500), capacity: 1).map(\.ideaID), ["newUnread"])
    }

    // MARK: - The record on the device

    func testTheRecordKeepsWhatItFollowsAndItsNotificationsAcrossLaunches() throws {
        let suite = temporarySuiteName()
        var clock = Self.day
        let store = IdeaUpdateStore(defaults: UserDefaults(suiteName: suite), now: { clock })
        store.follow("a", isOwn: true, seen: .open)
        clock = Self.day.addingTimeInterval(60)
        store.follow("b", isOwn: false, seen: .planned)
        store.takeIn(.init(listed: [row("a", .planned)]), isVisible: { _ in true })
        let a = try XCTUnwrap(store.notifications.first)
        store.markRead([a.id])
        store.markUnread([a.id])
        store.markRead([a.id])

        let reopened = IdeaUpdateStore(defaults: UserDefaults(suiteName: suite), now: { clock })
        XCTAssertEqual(reopened.followed, store.followed)
        XCTAssertEqual(reopened.ids, ["b", "a"])
        XCTAssertEqual(reopened.notifications, store.notifications)
        XCTAssertEqual(reopened.notifications.first?.readAt, clock)
        XCTAssertEqual(reopened.notifications.first?.date, clock)
    }

    /// Decision 7A: a read that lists an idea the board now keeps off (a
    /// blocked author, a report) forgets its notifications, for good: they
    /// do not come back on the next launch.
    func testAReadThatListsAnIdeaKeptOffForgetsItsNotifications() throws {
        let suite = temporarySuiteName()
        let store = IdeaUpdateStore(defaults: UserDefaults(suiteName: suite), now: { Self.day })
        store.follow("a", isOwn: false, seen: .open)
        store.follow("b", isOwn: false, seen: .open)
        store.takeIn(.init(listed: [row("a", .planned), row("b", .planned)]), isVisible: { _ in true })
        XCTAssertEqual(Set(changes(store.notifications)), ["a:planned", "b:planned"])

        store.takeIn(.init(listed: [row("a", .planned), row("b", .planned)]), isVisible: { $0.id != "a" })
        XCTAssertEqual(changes(store.notifications), ["b:planned"])
        XCTAssertEqual(store.ids.sorted(), ["a", "b"], "still followed: only its notifications go")

        let reopened = IdeaUpdateStore(defaults: UserDefaults(suiteName: suite), now: { Self.day })
        XCTAssertEqual(changes(reopened.notifications), ["b:planned"])
    }

    func testFollowingAgainKeepsWhatItHadAndOnlyBecomesOwn() {
        let store = IdeaUpdateStore(defaults: nil, now: { Self.day })
        store.follow("a", isOwn: false, seen: .open)
        store.follow("A", isOwn: false, seen: .shipped)
        XCTAssertEqual(store.followed, [followed("a", seen: .open)])
        store.follow("a", isOwn: true, seen: .shipped)
        XCTAssertEqual(store.followed, [followed("a", seen: .open, isOwn: true)])
    }

    func testTakingAVoteBackStopsFollowingOnlyAVotedIdeaAndKeepsItsNotifications() {
        let store = IdeaUpdateStore(defaults: nil, now: { Self.day })
        store.follow("voted", isOwn: false, seen: .open)
        store.follow("sent", isOwn: true, seen: .open)
        store.takeIn(.init(listed: [row("voted", .planned)]), isVisible: { _ in true })
        store.unfollowVote("voted")
        store.unfollowVote("sent")
        XCTAssertEqual(store.ids, ["sent"])
        XCTAssertFalse(store.follows("voted"))
        XCTAssertEqual(changes(store.notifications), ["voted:planned"])
    }

    func testTheRecordKeepsTheNewestFollowedPastItsCapacity() {
        var clock = Self.day
        let store = IdeaUpdateStore(defaults: nil, now: { clock })
        for index in 0...IdeaUpdateStore.capacity {
            clock = Self.day.addingTimeInterval(TimeInterval(index))
            store.follow("idea-\(index)", isOwn: false, seen: .open)
        }
        XCTAssertEqual(store.followed.count, IdeaUpdateStore.capacity)
        XCTAssertFalse(store.follows("idea-0"))
        XCTAssertTrue(store.follows("idea-\(IdeaUpdateStore.capacity)"))
    }

    func testARecordThatDoesNotReadInPartKeepsTheRest() throws {
        let suite = temporarySuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let json = #"[{"id":"a","isOwn":true,"seen":"planned","followedAt":0},{"isOwn":false},{"id":"b","seen":42}]"#
        defaults.set(Data(json.utf8), forKey: IdeaUpdateStore.Key.followed)
        let notes = #"[{"ideaID":"a","status":"planned","date":0,"title":"A","readAt":"x"},{"ideaID":"b"},{"ideaID":"c","status":"shipped","date":10,"title":"C"},{"ideaID":"d","status":"shipped","date":20}]"#
        defaults.set(Data(notes.utf8), forKey: IdeaUpdateStore.Key.notifications)
        let store = IdeaUpdateStore(defaults: defaults, now: { Date(timeIntervalSinceReferenceDate: 100) })
        XCTAssertEqual(store.ids, ["a", "b"])
        XCTAssertEqual(store.followed.first?.seen, .planned)
        XCTAssertNil(store.followed.last?.seen)
        XCTAssertEqual(changes(store.notifications), ["a:planned", "c:shipped"])
        XCTAssertEqual(store.notifications.map(\.isRead), [false, false], "a date that does not read leaves it unread")
    }

    func testTheBaselineIsTakenOnce() {
        let suite = temporarySuiteName()
        let store = IdeaUpdateStore(defaults: UserDefaults(suiteName: suite))
        XCTAssertFalse(store.hasTakenBaseline)
        store.recordBaselineTaken()
        XCTAssertTrue(IdeaUpdateStore(defaults: UserDefaults(suiteName: suite)).hasTakenBaseline)

        let inMemory = IdeaUpdateStore(defaults: nil)
        XCTAssertFalse(inMemory.hasTakenBaseline)
        inMemory.recordBaselineTaken()
        XCTAssertTrue(inMemory.hasTakenBaseline)
    }

    func testItWritesInTheSDKsSuiteUnderItsOwnKeys() {
        XCTAssertEqual(IdeaUpdateStore.Key.followed, "com.feedzzie.sdk.ideaUpdates")
        XCTAssertEqual(IdeaUpdateStore.Key.notifications, "com.feedzzie.sdk.ideaUpdates.notifications")
        XCTAssertTrue(IdeaUpdateStore.Key.baseline.hasPrefix("com.feedzzie.sdk."))
    }

    // MARK: - When, in words

    func testTheTimeOfANotificationInWords() {
        let calendar = Calendar(identifier: .gregorian)
        let english = Locale(identifier: "en_US")
        let spanish = Locale(identifier: "es_ES")
        let now = Self.day
        XCTAssertEqual(FZNotificationTime.text(now.addingTimeInterval(-2 * 3600), now: now, calendar: calendar, locale: english), "2 hr. ago")
        XCTAssertEqual(FZNotificationTime.text(now.addingTimeInterval(-2 * 3600), now: now, calendar: calendar, locale: spanish), "hace 2 h")
        XCTAssertEqual(FZNotificationTime.text(now.addingTimeInterval(-30 * 3600), now: now, calendar: calendar, locale: spanish), "ayer")
        XCTAssertEqual(FZNotificationTime.spokenText(now.addingTimeInterval(-2 * 3600), now: now, calendar: calendar, locale: english), "2 hours ago")
        XCTAssertEqual(
            FZNotificationTime.text(now.addingTimeInterval(-10 * Self.dayLength), now: now, calendar: calendar, locale: spanish),
            FZSavedCopyNotice.day(now.addingTimeInterval(-10 * Self.dayLength), now: now, calendar: calendar, locale: spanish),
            "past a week, the day"
        )
        XCTAssertEqual(FZNotificationTime.text(now.addingTimeInterval(60), now: now, calendar: calendar, locale: english), "now", "a clock behind the change says now")
    }

    func testTheBadgeSaysAtMost99Plus() {
        XCTAssertEqual(FZUnreadBadge.text(3), "3")
        XCTAssertEqual(FZUnreadBadge.text(99), "99")
        XCTAssertEqual(FZUnreadBadge.text(100), "99+")
    }
}
