import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.4.0, "Notifications", on the board and in
/// ``Feedzzie/ideaUpdatesCount()``, against a server with state and the
/// test's own clock:
/// - an idea the person voted on or sent that moves forward is a notification
///   on the next board, unread until it is tapped, swiped as read or all are
///   marked read; opening the board or the screen marks nothing;
/// - an idea they sent that is declined notifies with its own status; one
///   they only voted on says nothing;
/// - a network failure makes no update;
/// - votes cast before this version start with no news, from the board's
///   `/votes/batch`; ideas sent before it start from what "My ideas" kept;
/// - updates are found on opening the board and after a real load, never on
///   a tab change that loads nothing;
/// - ideas the board keeps off never show, and those the server no longer
///   lists are forgotten;
/// - `Feedzzie.config.ideaUpdates = .hide` shows, keeps and sends nothing.
final class IdeaUpdatesTests: XCTestCase {

    private var state: MockURLProtocolState!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
    }

    override func tearDown() {
        state.unregister()
        state = nil
        MainActor.assumeIsolated {
            Feedzzie.config = FeedzzieConfig()
            Feedzzie.reset()
        }
        super.tearDown()
    }

    // MARK: - Helpers

    /// A clock that moves only when the test moves it.
    @MainActor
    private final class TestClock {
        private(set) var now = ContinuousClock().now

        func advance(_ duration: Duration) {
            now = now.advanced(by: duration)
        }
    }

    private static let day = Date(timeIntervalSince1970: 1_795_000_000)

    private func serve(_ rows: [UpdatesServer.Row], voted: Set<String> = []) -> UpdatesServer {
        let server = UpdatesServer(rows, voted: voted)
        state.respond { server.answer($0) }
        return server
    }

    /// A client that sends each request once: a failure is a failure.
    private func makeClient() -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            bundleId: nil,
            session: URLSession(configuration: state.makeConfiguration()),
            maxRetries: 0,
            pause: { _ in }
        )
    }

    /// The device's records, in memory, shared by the boards of one test as
    /// the app's are by its boards.
    @MainActor
    private struct Device {
        let reader: FZIdeaUpdatesReader
        let sent: SentIdeaStore
        let pending: PendingIdeaStore
        let moderation: BoardModerationStore
    }

    @MainActor
    private func makeDevice(
        _ clock: TestClock,
        store: IdeaUpdateStore? = nil,
        sent: SentIdeaStore = SentIdeaStore(defaults: nil),
        pending: PendingIdeaStore = PendingIdeaStore(defaults: nil),
        moderation: BoardModerationStore = BoardModerationStore(defaults: nil)
    ) -> Device {
        let reader = FZIdeaUpdatesReader(
            store: store ?? IdeaUpdateStore(defaults: nil, now: { Self.day }),
            sent: sent,
            pending: pending,
            moderation: moderation,
            clock: { clock.now }
        )
        return Device(reader: reader, sent: sent, pending: pending, moderation: moderation)
    }

    /// A board of `perPage` ideas a page on `device`.
    @MainActor
    private func makeBoard(_ device: Device, _ clock: TestClock, perPage: Int = 20) -> FeedbackListVM {
        FeedbackListVM(
            client: makeClient(),
            anonymousID: "anon-1",
            moderation: device.moderation,
            pendingIdeas: device.pending,
            sentIdeas: device.sent,
            ideaUpdates: device.reader,
            now: { clock.now },
            perPage: perPage
        )
    }

    private static func idea(_ id: String, _ status: IdeaStatus) -> Idea {
        Idea(id: id, title: "Idea \(id)", status: status, voteCount: 0, commentCount: 0, createdAt: day)
    }

    /// The board's unread notifications, as "id:status:own" or
    /// "id:status:voted", newest first.
    @MainActor
    private func news(_ board: FeedbackListVM) -> [String] {
        board.notifications.filter { !$0.isRead }.map(Self.describe)
    }

    /// The board's read notifications, as ``news(_:)`` writes them.
    @MainActor
    private func earlier(_ board: FeedbackListVM) -> [String] {
        board.notifications.filter(\.isRead).map(Self.describe)
    }

    private static func describe(_ notification: FZIdeaNotification) -> String {
        "\(notification.ideaID):\(notification.status.rawValue):\(notification.isOwn ? "own" : "voted")"
    }

    // MARK: - An idea voted on

    /// Voted on one board, shipped on the server: the next board has it as
    /// an unread notification, with the bell's count. Opening boards marks
    /// nothing (decision N3); tapping it marks it read, and it moves to
    /// "Earlier" on every board after.
    @MainActor
    func testAVotedIdeaThatMovesForwardIsUnreadUntilTapped() async throws {
        let clock = TestClock()
        let device = makeDevice(clock)
        let server = serve([.init(id: "a", status: "open", votes: 5), .init(id: "b", status: "open", votes: 1)])

        let first = makeBoard(device, clock)
        await first.loadUnlessRecent()
        await first.toggleVote(try XCTUnwrap(first.ideas.first { $0.id == "a" }))
        XCTAssertTrue(device.reader.store.follows("a"), "a vote is followed")
        XCTAssertEqual(news(first), [])
        XCTAssertEqual(first.unreadNotificationsCount, 0)

        server.update { $0[0].status = "shipped" }
        clock.advance(.seconds(61))
        let second = makeBoard(device, clock)
        await second.loadUnlessRecent()
        XCTAssertEqual(news(second), ["a:shipped:voted"])
        XCTAssertEqual(second.unreadNotificationsCount, 1, "the bell's badge")
        let notification = try XCTUnwrap(second.notifications.first)
        XCTAssertEqual(notification.title, "Idea a")
        XCTAssertEqual(second.idea(for: notification)?.id, "a", "a tap opens the idea the board knows")

        // Coming back to the board, and another board, mark nothing.
        await second.loadUnlessRecent()
        clock.advance(.seconds(61))
        let third = makeBoard(device, clock)
        await third.loadUnlessRecent()
        XCTAssertEqual(news(third), ["a:shipped:voted"], "opening marks nothing")

        // Tapped: read, in "Earlier", here and on the next board.
        third.markNotificationRead(try XCTUnwrap(third.notifications.first))
        XCTAssertEqual(news(third), [])
        XCTAssertEqual(earlier(third), ["a:shipped:voted"])
        XCTAssertEqual(third.unreadNotificationsCount, 0)
        clock.advance(.seconds(61))
        let fourth = makeBoard(device, clock)
        await fourth.loadUnlessRecent()
        XCTAssertEqual(news(fourth), [])
        XCTAssertEqual(earlier(fourth), ["a:shipped:voted"], "read ones stay, for 30 days")
    }

    @MainActor
    func testAVoteTakenBackStopsFollowingTheIdea() async throws {
        let clock = TestClock()
        let device = makeDevice(clock)
        _ = serve([.init(id: "a", status: "open", votes: 5)])
        let board = makeBoard(device, clock)
        await board.loadUnlessRecent()
        let idea = try XCTUnwrap(board.ideas.first)

        await board.toggleVote(idea)
        XCTAssertTrue(device.reader.store.follows("a"))
        await board.toggleVote(idea)
        XCTAssertFalse(device.reader.store.follows("a"))
    }

    // MARK: - Declined

    /// Decision 1C: the person's own idea declined is news; an idea they
    /// only voted on says nothing when it is declined. Decision N6: it shows
    /// the idea's own status, unlikely to build or closed, not "Declined".
    @MainActor
    func testADeclinedIdeaShowsOnlyWhenTheUserSentIt() async throws {
        let clock = TestClock()
        let sent = SentIdeaStore(defaults: nil)
        sent.record(Self.idea("mine", .open), pending: false)
        let device = makeDevice(clock, sent: sent)
        let server = serve(
            [.init(id: "mine", status: "open", votes: 2), .init(id: "theirs", status: "open", votes: 1)],
            voted: ["theirs"]
        )
        let first = makeBoard(device, clock)
        await first.loadUnlessRecent()
        XCTAssertEqual(news(first), [])
        XCTAssertTrue(device.reader.store.follows("theirs"))

        server.update { rows in
            rows[0].status = "unlikely_to_build"
            rows[1].status = "closed"
        }
        clock.advance(.seconds(61))
        let second = makeBoard(device, clock)
        await second.loadUnlessRecent()

        XCTAssertEqual(news(second), ["mine:unlikely_to_build:own"])
        XCTAssertEqual(FZStrings.string("feedzzie.status.declined"), "feedzzie.status.declined", "no Declined label any more")
    }

    // MARK: - Network failures

    /// A read that fails, of the board or of the ideas it did not list,
    /// makes no update; the read after it that succeeds does.
    @MainActor
    func testANetworkFailureMakesNoUpdate() async throws {
        let clock = TestClock()
        let device = makeDevice(clock)
        device.reader.follow(vote: "z", status: .planned)
        // Two ideas a page: `z`, with the fewest votes, is not on the first.
        let server = serve([
            .init(id: "a", status: "open", votes: 9),
            .init(id: "b", status: "open", votes: 8),
            .init(id: "z", status: "shipped", votes: 1),
        ])

        server.failNextIdsReads(1)
        let first = makeBoard(device, clock, perPage: 2)
        await first.loadUnlessRecent()
        XCTAssertEqual(first.ideas.map(\.id), ["a", "b"])
        XCTAssertTrue(server.log.contains("GET /ideas ids=z"), "\(server.log)")
        XCTAssertEqual(news(first), [], "a failed read makes no update")
        XCTAssertTrue(device.reader.notifications.isEmpty)
        XCTAssertTrue(device.reader.store.follows("z"), "a failed read forgets nothing")

        server.failNextPages(1)
        let offline = makeBoard(device, clock, perPage: 2)
        await offline.loadUnlessRecent()
        XCTAssertNotNil(offline.loadErrorMessage)
        XCTAssertEqual(news(offline), [], "a board that cannot load makes no update")

        clock.advance(.seconds(61))
        let online = makeBoard(device, clock, perPage: 2)
        await online.loadUnlessRecent()
        XCTAssertEqual(news(online), ["z:shipped:voted"], "the read that succeeds does")
    }

    // MARK: - What the device knew before 0.4.0

    /// A vote cast before this version is not on the device: the board's
    /// `/votes/batch` says it, and it starts from the status the board
    /// shows, with no news. Its next change is news.
    @MainActor
    func testAVoteCastBeforeThisVersionStartsWithNoNews() async throws {
        let clock = TestClock()
        let device = makeDevice(clock)
        let server = serve(
            [.init(id: "c", status: "planned", votes: 4), .init(id: "d", status: "shipped", votes: 2)],
            voted: ["c", "d"]
        )

        let first = makeBoard(device, clock)
        await first.loadUnlessRecent()
        XCTAssertEqual(news(first), [], "planned and shipped before: nothing new")
        XCTAssertTrue(device.reader.store.follows("c"))
        XCTAssertTrue(device.reader.store.follows("d"))
        XCTAssertEqual(server.log.filter { $0.hasPrefix("POST /votes/batch") }.count, 1, "asked once, with the page")

        server.update { $0[0].status = "in_progress" }
        clock.advance(.seconds(61))
        let second = makeBoard(device, clock)
        await second.loadUnlessRecent()
        XCTAssertEqual(news(second), ["c:in_progress:voted"])
    }

    /// Decision 3A: an idea sent before this version is compared with the
    /// status "My ideas" kept, so one that moved on since shows once; one in
    /// review the server does not list yet is neither news nor forgotten.
    @MainActor
    func testAnIdeaSentBeforeThisVersionComparesWithWhatMyIdeasKept() async throws {
        let clock = TestClock()
        let sent = SentIdeaStore(defaults: nil)
        sent.record(Self.idea("sent", .open), pending: false)
        sent.record(Self.idea("review", .open), pending: true)
        let device = makeDevice(clock, sent: sent)
        _ = serve([
            .init(id: "sent", status: "planned", votes: 3),
            .init(id: "review", status: "open", votes: 0, isPublic: false),
        ])

        let board = makeBoard(device, clock)
        await board.loadUnlessRecent()

        XCTAssertEqual(news(board), ["sent:planned:own"])
        XCTAssertTrue(device.reader.store.follows("review"), "in review: the server lists it once approved")
        XCTAssertTrue(device.reader.store.hasTakenBaseline)
    }

    // MARK: - When updates are found

    /// On opening the board and after a real load; a new tab or order that
    /// loads nothing finds nothing, even with news on the device.
    @MainActor
    func testUpdatesAreFoundOnOpeningAndAfterARealLoadNotOnATabChange() async throws {
        let clock = TestClock()
        let device = makeDevice(clock)
        device.reader.follow(vote: "a", status: .open)
        device.reader.follow(vote: "b", status: .open)
        let server = serve([.init(id: "a", status: "open", votes: 5), .init(id: "b", status: "open", votes: 3)])

        let board = makeBoard(device, clock)
        await board.loadUnlessRecent()
        XCTAssertEqual(news(board), [])

        // News the device learned elsewhere (as `ideaUpdatesCount()` would).
        server.update { $0[0].status = "planned" }
        device.reader.takeIn(page: [Self.idea("a", .planned)])
        XCTAssertEqual(device.reader.notifications.map(\.ideaID), ["a"])
        let requests = server.log
        await board.setStatusFilter(.planned)
        await board.setStatusFilter(nil)
        await board.setSort(.recent)
        await board.setSort(.top)
        XCTAssertEqual(server.log, requests, "a whole board within its minute loads nothing")
        XCTAssertEqual(news(board), [], "a tab change that loads nothing finds nothing")
        board.markAllNotificationsRead()
        XCTAssertEqual(news(board), [], "marking finds nothing new either")
        XCTAssertEqual(device.reader.unreadCount, 1)

        // Coming back to the board: it shows what the device has, sending nothing.
        await board.loadUnlessRecent()
        XCTAssertEqual(server.log, requests)
        XCTAssertEqual(board.notifications.map(\.ideaID), ["a"])

        // A real load: a pull to refresh past its wait.
        server.update { $0[1].status = "in_progress" }
        clock.advance(.seconds(11))
        await board.refresh()
        XCTAssertEqual(news(board), ["b:in_progress:voted", "a:planned:voted"])
    }

    /// A followed idea the board took in on a later page, and that the next
    /// load's first page does not list, is still asked about by id: past the
    /// minute, its move forward is a notification.
    @MainActor
    func testAFollowedIdeaOfALaterPageIsAskedAboutWhenTheFirstPageLoadsAgain() async throws {
        let clock = TestClock()
        let device = makeDevice(clock)
        let server = serve([.init(id: "a", status: "open", votes: 5), .init(id: "x", status: "open", votes: 1)])
        let board = makeBoard(device, clock, perPage: 1)
        await board.loadUnlessRecent()
        await board.loadMore()
        await board.toggleVote(try XCTUnwrap(board.ideas.first { $0.id == "x" }))
        XCTAssertTrue(device.reader.store.follows("x"))

        server.update { $0[1].status = "planned" }
        clock.advance(.seconds(61))
        await board.loadUnlessRecent()
        XCTAssertTrue(server.log.contains("GET /ideas ids=x"), "\(server.log)")
        XCTAssertEqual(news(board), ["x:planned:voted"])
    }

    // MARK: - Ideas the person can no longer see

    /// Decision 7A: an idea the board keeps off never shows, and one a
    /// successful read no longer lists is forgotten, with no notice.
    @MainActor
    func testIdeasTheUserCannotSeeNeverShowAndGoneOnesAreForgotten() async throws {
        let clock = TestClock()
        let device = makeDevice(clock)
        device.reader.follow(vote: "hidden", status: .open)
        device.reader.follow(vote: "gone", status: .open)
        device.moderation.hide(Self.idea("hidden", .open))
        _ = serve([
            .init(id: "hidden", status: "shipped", votes: 5),
            .init(id: "gone", status: "open", votes: 1, isPublic: false),
        ])

        let board = makeBoard(device, clock)
        await board.loadUnlessRecent()

        XCTAssertEqual(news(board), [])
        XCTAssertTrue(device.reader.notifications.isEmpty, "\(device.reader.store.followed)")
        XCTAssertFalse(device.reader.store.follows("gone"), "a successful read did not list it")

        device.moderation.showHiddenIdeas()
        XCTAssertTrue(device.reader.notifications.isEmpty, "its status was taken in while hidden")
    }

    /// Decision 7A: blocking an author forgets their notifications at once,
    /// with no read, and they stay gone on the next launch, before any read
    /// lists the idea again.
    @MainActor
    func testBlockingAnAuthorForgetsTheirNotificationsAtOnce() async throws {
        let clock = TestClock()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: temporarySuiteName()))
        let sent = SentIdeaStore(defaults: nil)
        let pending = PendingIdeaStore(defaults: nil)
        let moderation = BoardModerationStore(defaults: nil)
        let reader = FZIdeaUpdatesReader(
            store: IdeaUpdateStore(defaults: defaults, now: { Self.day }),
            sent: sent,
            pending: pending,
            moderation: moderation,
            clock: { clock.now }
        )
        let device = Device(reader: reader, sent: sent, pending: pending, moderation: moderation)
        reader.follow(vote: "x", status: .open)
        reader.follow(vote: "y", status: .open)
        let server = serve([
            .init(id: "x", status: "planned", votes: 5, author: "author-b"),
            .init(id: "y", status: "planned", votes: 3, author: "author-c"),
        ])
        let board = makeBoard(device, clock)
        await board.loadUnlessRecent()
        XCTAssertEqual(Set(news(board)), ["x:planned:voted", "y:planned:voted"])
        let requests = server.log

        board.blockAuthor(of: try XCTUnwrap(board.ideas.first { $0.id == "x" }))
        XCTAssertEqual(news(board), ["y:planned:voted"])
        XCTAssertEqual(board.unreadNotificationsCount, 1)
        XCTAssertEqual(reader.unreadCount, 1)
        XCTAssertEqual(server.log, requests, "no read")

        let relaunched = FZIdeaUpdatesReader(
            store: IdeaUpdateStore(defaults: defaults, now: { Self.day }),
            sent: sent,
            pending: pending,
            moderation: moderation,
            clock: { clock.now }
        )
        XCTAssertEqual(relaunched.notifications.map(\.ideaID), ["y"], "no row read yet")
        XCTAssertEqual(relaunched.unreadCount, 1)
    }

    /// Decision 7A: a vote taken back leaves its notification, which no read
    /// by id asks about again; once its author is blocked, the next page that
    /// lists the idea forgets it.
    @MainActor
    func testAPageForgetsTheNotificationOfAnIdeaNoLongerFollowedOnceItIsKeptOff() {
        let clock = TestClock()
        let device = makeDevice(clock)
        let planned = Idea(id: "x", title: "Idea x", status: .planned, voteCount: 1, commentCount: 0, createdAt: Self.day, authorRef: "author-b")
        device.reader.follow(vote: "x", status: .open)
        device.reader.takeIn(page: [planned])
        XCTAssertEqual(device.reader.store.notifications.map(\.ideaID), ["x"])
        device.reader.unfollowVote("x")
        XCTAssertFalse(device.reader.store.follows("x"))
        XCTAssertEqual(device.reader.store.notifications.map(\.ideaID), ["x"], "a vote taken back keeps its notification")

        device.moderation.blockAuthor(of: planned)
        device.reader.takeIn(page: [planned])
        XCTAssertTrue(device.reader.store.notifications.isEmpty)
        XCTAssertEqual(device.reader.unreadCount, 0)
    }

    // MARK: - Turned off

    @MainActor
    func testTurnedOffItShowsKeepsAndSendsNothing() async throws {
        Feedzzie.config.ideaUpdates = .hide
        let clock = TestClock()
        let sent = SentIdeaStore(defaults: nil)
        sent.record(Self.idea("mine", .open), pending: false)
        let device = makeDevice(clock, sent: sent)
        let server = serve(
            [
                .init(id: "a", status: "shipped", votes: 5),
                .init(id: "b", status: "planned", votes: 3),
                .init(id: "mine", status: "shipped", votes: 1),
            ],
            voted: ["a"]
        )

        let board = makeBoard(device, clock, perPage: 2)
        await board.loadUnlessRecent()
        await board.toggleVote(try XCTUnwrap(board.ideas.first { $0.id == "b" }))
        XCTAssertTrue(board.hasVoted(try XCTUnwrap(board.ideas.first { $0.id == "b" })))

        XCTAssertEqual(news(board), [])
        XCTAssertFalse(board.showsNotificationsBell, "no bell")
        XCTAssertTrue(device.reader.store.followed.isEmpty, "nothing followed")
        XCTAssertTrue(device.reader.store.notifications.isEmpty)
        XCTAssertFalse(device.reader.store.hasTakenBaseline)
        XCTAssertFalse(server.log.contains { $0.hasPrefix("GET /ideas ids=") }, "\(server.log)")
    }

    // MARK: - The app's badge

    @MainActor
    private func installRuntime(_ device: Device) {
        Feedzzie.runtime = Feedzzie.Runtime(
            apiKey: "fz_pub_test",
            baseURL: URL(string: "https://feedzzie.test")!,
            client: makeClient(),
            identity: AnonymousIdentity(service: "com.feedzzie.test.\(UUID().uuidString)", account: "anon"),
            store: SubscriptionStore(defaults: UserDefaults(suiteName: temporarySuiteName())!),
            updates: device.reader
        )
    }

    /// It reads once a minute at most, counts the unread notifications, marks
    /// nothing read, and answers the last number it knows when the read
    /// fails; the minute holds after a failed read too.
    @MainActor
    func testTheCountReadsOnceAMinuteAndMarksNothingRead() async throws {
        let clock = TestClock()
        let device = makeDevice(clock)
        device.reader.follow(vote: "a", status: .open)
        device.reader.follow(vote: "b", status: .planned)
        let server = serve([.init(id: "a", status: "shipped", votes: 5), .init(id: "b", status: "planned", votes: 3)])
        installRuntime(device)

        let count = await Feedzzie.ideaUpdatesCount()
        XCTAssertEqual(count, 1)
        XCTAssertEqual(server.log, ["GET /ideas ids=b,a"], "only the ids, 20 to a request")

        server.update { $0[1].status = "in_progress" }
        let within = await Feedzzie.ideaUpdatesCount()
        XCTAssertEqual(within, 1, "within the minute it answers from the device")
        XCTAssertEqual(server.log.count, 1)

        clock.advance(.seconds(61))
        server.failNextIdsReads(1)
        let failed = await Feedzzie.ideaUpdatesCount()
        XCTAssertEqual(failed, 1, "a failed read answers the last number known")
        XCTAssertEqual(server.log.count, 2)

        let afterFailure = await Feedzzie.ideaUpdatesCount()
        XCTAssertEqual(afterFailure, 1, "within the minute after a failed read it answers from the device")
        XCTAssertEqual(server.log.count, 2, "and sends no request")

        clock.advance(.seconds(61))
        let next = await Feedzzie.ideaUpdatesCount()
        XCTAssertEqual(next, 2, "past the minute it reads again")
        XCTAssertEqual(server.log.count, 3)
        XCTAssertEqual(device.reader.unreadCount, 2, "counting marks nothing as read")
    }

    @MainActor
    func testTheCountIsZeroWithNoRequestWhenItCannotHaveNews() async {
        let clock = TestClock()
        let device = makeDevice(clock)
        device.reader.follow(vote: "a", status: .open)
        let server = serve([.init(id: "a", status: "shipped", votes: 5)])

        Feedzzie.reset()
        let unconfigured = await Feedzzie.ideaUpdatesCount()
        XCTAssertEqual(unconfigured, 0, "no configure")

        installRuntime(device)
        Feedzzie.config.ideaUpdates = .hide
        let hidden = await Feedzzie.ideaUpdatesCount()
        XCTAssertEqual(hidden, 0, "turned off")
        XCTAssertEqual(server.log, [])
    }

    /// The board has the notifications the app's count found; opening it
    /// leaves the count, a swipe marks one read or unread again, and "Mark
    /// all as read" brings the count to 0.
    @MainActor
    func testTheCountIsTheUnreadNotificationsAndMarkAllBringsItToZero() async throws {
        let clock = TestClock()
        let device = makeDevice(clock)
        device.reader.follow(vote: "a", status: .open)
        device.reader.follow(vote: "b", status: .open)
        _ = serve([.init(id: "a", status: "shipped", votes: 5), .init(id: "b", status: "planned", votes: 2)])
        installRuntime(device)
        let before = await Feedzzie.ideaUpdatesCount()
        XCTAssertEqual(before, 2)

        let board = makeBoard(device, clock)
        await board.loadUnlessRecent()
        XCTAssertEqual(Set(news(board)), ["a:shipped:voted", "b:planned:voted"])
        let opened = await Feedzzie.ideaUpdatesCount()
        XCTAssertEqual(opened, 2, "opening the board marks nothing")

        let a = try XCTUnwrap(board.notifications.first { $0.ideaID == "a" })
        board.markNotificationRead(a)
        let swiped = await Feedzzie.ideaUpdatesCount()
        XCTAssertEqual(swiped, 1)
        board.markNotificationUnread(try XCTUnwrap(board.notifications.first { $0.ideaID == "a" }))
        XCTAssertEqual(board.unreadNotificationsCount, 2, "unread again")

        board.markAllNotificationsRead()
        XCTAssertEqual(board.unreadNotificationsCount, 0)
        XCTAssertEqual(Set(earlier(board)), ["a:shipped:voted", "b:planned:voted"], "all in Earlier")
        let after = await Feedzzie.ideaUpdatesCount()
        XCTAssertEqual(after, 0)
    }

    // MARK: - Erased while the app runs

    /// 0.4.1: the app empties the SDK's suite key by key while a board is
    /// open, as Hazlo's "Erase all data" does. The app's count reads 0 at
    /// once, the open board's bell and screen are empty on their next
    /// refresh, and a vote after it brings back no erased notification.
    @MainActor
    func testErasingTheSuiteWhileTheBoardIsOpenEmptiesTheBellAndTheCount() async throws {
        let name = temporarySuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let clock = TestClock()
        let device = makeDevice(
            clock,
            store: IdeaUpdateStore(defaults: defaults, now: { Self.day }),
            sent: SentIdeaStore(defaults: defaults),
            pending: PendingIdeaStore(defaults: defaults),
            moderation: BoardModerationStore(defaults: defaults)
        )
        let server = serve([.init(id: "a", status: "open", votes: 5), .init(id: "b", status: "open", votes: 1)])
        installRuntime(device)
        let board = makeBoard(device, clock)
        await board.loadUnlessRecent()
        await board.toggleVote(try XCTUnwrap(board.ideas.first { $0.id == "a" }))
        server.update { $0[0].status = "shipped" }
        clock.advance(.seconds(61))
        await board.loadUnlessRecent()
        XCTAssertEqual(news(board), ["a:shipped:voted"])
        let before = await Feedzzie.ideaUpdatesCount()
        XCTAssertEqual(before, 1)

        // Hazlo's forgetDeviceRecord, through the app's own UserDefaults.
        let app = try XCTUnwrap(UserDefaults(suiteName: name))
        let keys = (app.persistentDomain(forName: name) ?? [:]).keys
        XCTAssertTrue(keys.contains(IdeaUpdateStore.Key.notifications), "\(keys)")
        for key in keys {
            app.removeObject(forKey: key)
        }

        let after = await Feedzzie.ideaUpdatesCount()
        XCTAssertEqual(after, 0, "no relaunch needed")
        await board.loadUnlessRecent()
        XCTAssertEqual(board.notifications, [], "the open board's screen, on its next refresh")
        XCTAssertEqual(board.unreadNotificationsCount, 0, "and its bell")

        // A vote and a full load after the erase: the erased notification
        // does not come back, and the new vote is followed.
        await board.toggleVote(try XCTUnwrap(board.ideas.first { $0.id == "b" }))
        XCTAssertTrue(device.reader.store.follows("b"))
        clock.advance(.seconds(61))
        await board.refresh()
        XCTAssertEqual(board.notifications, [])
        XCTAssertEqual(defaults.data(forKey: IdeaUpdateStore.Key.notifications).flatMap {
            try? JSONDecoder().decode([FZIdeaNotification].self, from: $0)
        } ?? [], [], "nothing erased is written back")
        let last = await Feedzzie.ideaUpdatesCount()
        XCTAssertEqual(last, 0)

        // A change after the erase notifies as before.
        server.update { $0[1].status = "planned" }
        clock.advance(.seconds(61))
        await board.refresh()
        XCTAssertEqual(news(board), ["b:planned:voted"])
    }

    // MARK: - An idea sent from the board

    /// An idea sent now is followed from open while it awaits review, and
    /// the read leaves it alone until the server lists it.
    @MainActor
    func testAnIdeaSentInReviewIsFollowedAndNotAskedAbout() async throws {
        let clock = TestClock()
        let device = makeDevice(clock)
        let server = serve([.init(id: "a", status: "open", votes: 5)])
        server.createsPending = true
        let board = makeBoard(device, clock)
        await board.loadUnlessRecent()

        _ = await board.submitIdea(title: "Dark mode", description: nil, email: nil, acceptingRulesVersion: 1)
        let followed = try XCTUnwrap(device.reader.store.followed.first { $0.id == "new-1" })
        XCTAssertTrue(followed.isOwn)
        XCTAssertEqual(followed.seen, .open)

        clock.advance(.seconds(61))
        await board.refresh()
        XCTAssertFalse(server.log.contains { $0.hasPrefix("GET /ideas ids=") }, "\(server.log)")
        XCTAssertTrue(device.reader.store.follows("new-1"))
    }
}

/// A board server with state, as feedzzie.com answers the widget:
/// `GET /ideas` lists the public ideas by votes, a page of `per_page`, or,
/// with `ids`, the public ones among them; `POST /votes/batch` says which of
/// the ideas asked about this person voted on; `POST /votes` and
/// `DELETE /votes` cast and take back a vote; `GET /ideas/status` says
/// whether each idea is approved, pending or gone; `POST /ideas` creates an
/// open idea, public or pending. The next reads by id or of a page can fail
/// to connect instead.
private final class UpdatesServer: @unchecked Sendable {
    struct Row: Sendable {
        var id: String
        var status: String
        var votes: Int
        var author: String?
        var isPublic: Bool

        init(id: String, status: String, votes: Int, author: String? = nil, isPublic: Bool = true) {
            self.id = id
            self.status = status
            self.votes = votes
            self.author = author
            self.isPublic = isPublic
        }
    }

    private let lock = NSLock()
    private var _rows: [Row]
    private var voted: Set<String>
    private var idsFailures = 0
    private var pageFailures = 0
    private var created = 0
    private var _createsPending = false
    private var _log: [String] = []

    init(_ rows: [Row], voted: Set<String>) {
        _rows = rows
        self.voted = voted
    }

    /// The requests received, as "GET /ideas page=1", "GET /ideas ids=a,b"
    /// or "POST /votes/batch a,b".
    var log: [String] { lock.withLock { _log } }

    /// Whether `POST /ideas` creates an idea awaiting review.
    var createsPending: Bool {
        get { lock.withLock { _createsPending } }
        set { lock.withLock { _createsPending = newValue } }
    }

    func update(_ change: (inout [Row]) -> Void) {
        lock.withLock { change(&_rows) }
    }

    func failNextIdsReads(_ count: Int) {
        lock.withLock { idsFailures += count }
    }

    func failNextPages(_ count: Int) {
        lock.withLock { pageFailures += count }
    }

    func answer(_ request: URLRequest) -> MockResponse? {
        guard let url = request.url else { return nil }
        let path = url.path.replacingOccurrences(of: "/api/widget", with: "")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }) { _, last in last }
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        return lock.withLock {
            switch (request.httpMethod ?? "GET", path) {
            case ("GET", "/ideas"):
                let listed = _rows.filter(\.isPublic).sorted { $0.votes != $1.votes ? $0.votes > $1.votes : $0.id > $1.id }
                if let ids = query["ids"] {
                    _log.append("GET /ideas ids=\(ids)")
                    if idsFailures > 0 {
                        idsFailures -= 1
                        return .failure(.notConnectedToInternet)
                    }
                    let asked = Set(ids.split(separator: ",").map(String.init))
                    return Self.page(listed.filter { asked.contains($0.id) }, page: 1, perPage: 20, total: nil)
                }
                let page = Int(query["page"] ?? "1") ?? 1
                _log.append("GET /ideas page=\(page)" + (query["status"].map { " status=\($0)" } ?? ""))
                if pageFailures > 0 {
                    pageFailures -= 1
                    return .failure(.notConnectedToInternet)
                }
                let inStatus = listed.filter { query["status"] == nil || $0.status == query["status"] }
                let perPage = Int(query["per_page"] ?? "20") ?? 20
                let start = min((page - 1) * perPage, inStatus.count)
                return Self.page(Array(inStatus[start..<min(start + perPage, inStatus.count)]), page: page, perPage: perPage, total: inStatus.count)
            case ("POST", "/votes/batch"):
                let ids = body["idea_ids"] as? [String] ?? []
                _log.append("POST /votes/batch " + ids.sorted().joined(separator: ","))
                let votes = ids.map { #""\#($0)": \#(voted.contains($0))"# }.joined(separator: ",")
                return .json(statusCode: 200, string: #"{ "votes": { \#(votes) } }"#)
            case ("POST", "/votes"):
                let id = body["idea_id"] as? String ?? ""
                _log.append("POST /votes \(id)")
                guard !voted.contains(id), let index = _rows.firstIndex(where: { $0.id == id }) else {
                    return .json(statusCode: 409, string: #"{ "error": "Already voted" }"#)
                }
                voted.insert(id)
                _rows[index].votes += 1
                return .json(statusCode: 201, string: "{}")
            case ("DELETE", "/votes"):
                let id = body["idea_id"] as? String ?? ""
                _log.append("DELETE /votes \(id)")
                guard voted.remove(id) != nil, let index = _rows.firstIndex(where: { $0.id == id }) else {
                    return .json(statusCode: 404, string: #"{ "error": "Not found" }"#)
                }
                _rows[index].votes -= 1
                return .json(statusCode: 200, string: "{}")
            case ("GET", "/ideas/status"):
                let ids = (query["ids"] ?? "").split(separator: ",").map(String.init)
                _log.append("GET /ideas/status \(ids.joined(separator: ","))")
                let entries = ids.map { id -> String in
                    let row = _rows.first { $0.id == id }
                    let status = row.map { $0.isPublic ? "approved" : "pending" } ?? "gone"
                    return #"{ "id": "\#(id)", "status": "\#(status)" }"#
                }
                return .json(statusCode: 200, string: #"{ "ideas": [\#(entries.joined(separator: ","))] }"#)
            case ("POST", "/ideas"):
                created += 1
                let row = Row(id: "new-\(created)", status: "open", votes: 0, isPublic: !_createsPending)
                _rows.append(row)
                _log.append("POST /ideas")
                return .json(statusCode: 201, string: #"{ "idea": \#(Self.json(row)), "pending": \#(_createsPending) }"#)
            default:
                return nil
            }
        }
    }

    private static func page(_ rows: [Row], page: Int, perPage: Int, total: Int?) -> MockResponse {
        let total = total ?? rows.count
        let hasMore = (page - 1) * perPage + rows.count < total
        return .json(statusCode: 200, string: #"""
        { "ideas": [\#(rows.map(json).joined(separator: ","))], "total": \#(total), "hasMore": \#(hasMore),
          "pagination": { "page": \#(page), "per_page": \#(perPage), "total": \#(total),
                          "total_pages": \#(max(1, (total + perPage - 1) / perPage)), "has_more": \#(hasMore) } }
        """#)
    }

    private static func json(_ row: Row) -> String {
        let author = row.author.map { #""\#($0)""# } ?? "null"
        return #"""
        { "id": "\#(row.id)", "title": "Idea \#(row.id)", "description": null, "status": "\#(row.status)",
          "vote_count": \#(row.votes), "comment_count": 0,
          "created_at": "2026-10-10T10:00:00.000Z", "topic": null, "author_ref": \#(author) }
        """#
    }
}
