import Combine
import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.3.5: a new status tab or order never empties the board.
///
/// Until 0.3.4 each one emptied the list, showed a spinner for as long as the
/// server took, and sent two reads (`GET /ideas` and `POST /votes/batch`),
/// even on a board whose "All" already held every idea; a vote could look
/// undone for a moment after coming back to a tab. Now:
/// - a board whose "All" fits one page shows every tab and order from it,
///   filtered and ordered here as the server orders them, with no request
///   for a minute (``FZBoardFreshness``), and past it shows them at once and
///   loads "All" behind them;
/// - a longer board shows at once the ideas it already knows in the tab, in
///   the server's order, and its page after; a spinner only for a tab with
///   no idea known;
/// - the votes are kept: only ideas never seen are asked about;
/// - a load that fails keeps the tab's own ideas with the notice, never
///   another tab's; with none, the failure;
/// - coming back to the board within a minute sends nothing.
///
/// The server is a fake one with state, which orders and cuts its pages as
/// feedzzie.com does, and the clock is the test's own: nothing sleeps but the
/// waits a 429 asks for.
final class BoardReloadTests: XCTestCase {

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
            Feedzzie.onEvent = nil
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

    /// What the board published, in order: every value of its ideas (their
    /// ids) and of its spinner, after the moment the watch began.
    private final class Frames {
        var ideas: [[String]] = []
        var spinner: [Bool] = []
        var counts: [String: [Int]] = [:]
    }

    /// The six ideas of a board that fits one page of 20: two open ones tied
    /// on votes (`a`, `b`), and `b` and `c` tied on their day, so the server's
    /// order breaks both ties by the greater id.
    private static let board: [FakeBoard.Row] = [
        .init(id: "a", status: "open", votes: 5, day: 10, author: "author-a"),
        .init(id: "b", status: "open", votes: 5, day: 12, author: "author-b"),
        .init(id: "c", status: "planned", votes: 9, day: 12, author: "author-c"),
        .init(id: "d", status: "in_progress", votes: 1, day: 1, author: "author-d"),
        .init(id: "e", status: "shipped", votes: 3, day: 20, author: "author-e"),
        .init(id: "f", status: "under_consideration", votes: 2, day: 5, author: "author-f"),
    ]

    /// A server answering with `rows`.
    private func serve(_ rows: [FakeBoard.Row] = BoardReloadTests.board) -> FakeBoard {
        let server = FakeBoard(rows)
        state.respond { server.answer($0) }
        return server
    }

    /// A client that sends a failed read once more (the default) at once, or,
    /// with `waits`, after the wait a 429 asks for.
    private func makeClient(waits: Bool = false) -> FeedzzieAPIClient {
        if waits {
            return FeedzzieAPIClient(
                baseURL: URL(string: "https://feedzzie.test")!,
                apiKey: "fz_pub_test",
                bundleId: nil,
                configuration: state.makeConfiguration()
            )
        }
        return FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            bundleId: nil,
            session: URLSession(configuration: state.makeConfiguration()),
            pause: { _ in }
        )
    }

    /// A board of `perPage` ideas a page: 20, which holds the whole board, or
    /// 3, which makes it a long one.
    @MainActor
    private func makeBoard(
        _ clock: TestClock,
        perPage: Int = 20,
        waits: Bool = false,
        moderation: BoardModerationStore? = nil,
        unsent: UnsentWritesStore? = nil
    ) -> FeedbackListVM {
        FeedbackListVM(
            client: makeClient(waits: waits),
            anonymousID: "anon-1",
            moderation: moderation,
            unsent: unsent,
            now: { clock.now },
            perPage: perPage
        )
    }

    /// Starts noting what `board` publishes.
    @MainActor
    private func watch(_ board: FeedbackListVM, counting ids: [String] = []) -> (Frames, () -> Void) {
        let frames = Frames()
        let ideas = board.$ideas.dropFirst().sink { shown in
            frames.ideas.append(shown.map(\.id))
            for id in ids {
                if let idea = shown.first(where: { $0.id == id }) {
                    frames.counts[id, default: []].append(idea.voteCount)
                }
            }
        }
        let spinner = board.$isLoadingInitial.dropFirst().sink { frames.spinner.append($0) }
        return (frames, { ideas.cancel(); spinner.cancel() })
    }

    /// The server's order of `status` by `sort`, every page.
    private func order(_ server: FakeBoard, _ status: IdeaStatus?, _ sort: IdeaSort = .top) -> [String] {
        server.order(status: status?.rawValue, sort: sort == .recent ? "recent" : nil)
    }

    /// Waits until the server has received `request`, for up to two seconds.
    @MainActor
    private func waitFor(_ request: String, on server: FakeBoard) async throws {
        for _ in 0..<2_000 where !server.log.contains(request) {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertTrue(server.log.contains(request), "the server never received \(request): \(server.log)")
    }

    /// Waits until `condition` holds, for up to two seconds.
    @MainActor
    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<2_000 where !condition() {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertTrue(condition(), "never: \(what)")
    }

    private let waitThenAnswer = MockResponse(statusCode: 429, headers: ["Retry-After": "0.3"])
    private let unavailable = MockResponse.json(statusCode: 503, string: #"{ "error": "down" }"#)

    // MARK: - A2: a board whose "All" fits one page

    /// Every tab in both orders comes from "All", in the server's own order,
    /// both ties included, with no request, no spinner and never an empty
    /// list, all within the minute. Until 0.3.4 each sent two reads and showed
    /// an empty list with a spinner.
    @MainActor
    func testOnAWholeBoardEveryTabAndOrderSendsNothingAndKeepsTheServersOrder() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock)
        await board.loadInitial()
        XCTAssertEqual(server.log, ["GET /ideas page=1", "POST /votes/batch a,b,c,d,e,f"])
        XCTAssertEqual(board.ideas.map(\.id), ["c", "b", "a", "e", "f", "d"], "votes, then the greater id")
        let sent = server.log.count
        let (frames, stop) = watch(board)
        defer { stop() }

        let statuses: [IdeaStatus?] = [nil, .underConsideration] + IdeaStatus.flow
        for sort in [IdeaSort.recent, .top] {
            await board.setSort(sort)
            for status in statuses {
                clock.advance(.seconds(4))
                await board.setStatusFilter(status)
                let name = "\(status?.rawValue ?? "all"), \(sort)"
                XCTAssertEqual(board.ideas.map(\.id), order(server, status, sort), name)
                XCTAssertFalse(board.isLoadingInitial, name)
                XCTAssertFalse(board.hasMore, name)
                XCTAssertNil(board.loadErrorMessage, name)
            }
        }
        XCTAssertEqual(order(server, nil, .recent), ["e", "c", "b", "a", "f", "d"], "the date, then the greater id")
        XCTAssertEqual(Array(server.log.dropFirst(sent)), [], "no request for a tab or an order")
        XCTAssertFalse(frames.ideas.contains([]), "never an empty list: \(frames.ideas)")
        XCTAssertFalse(frames.spinner.contains(true), "never a spinner")
        XCTAssertEqual(board.counts?.all, 6, "the tabs keep their numbers")
    }

    /// Past the minute a tab shows its ideas at once, with no spinner, and
    /// "All" loads behind them: one read, and the votes of the new idea only.
    /// The answer brings a new idea into the tab and takes away one that moved
    /// to "Planned", which shows there, and the board is recent again.
    @MainActor
    func testPastTheMinuteATabShowsAtOnceAndAllLoadsBehindIt() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock)
        await board.loadInitial()
        server.update { rows in
            rows.append(.init(id: "g", status: "open", votes: 7, day: 15))
            rows[0].status = "planned"
        }
        clock.advance(FZBoardFreshness.interval)
        let sent = server.log.count
        let (frames, stop) = watch(board)
        defer { stop() }

        await board.setStatusFilter(.open)

        XCTAssertEqual(Array(server.log.dropFirst(sent)), ["GET /ideas page=1", "POST /votes/batch g"], "2 reads at most")
        XCTAssertEqual(frames.ideas.first, ["b", "a"], "the open ideas known, at once")
        XCTAssertEqual(board.ideas.map(\.id), order(server, .open))
        XCTAssertEqual(board.ideas.map(\.id), ["g", "b"])
        XCTAssertFalse(frames.ideas.contains([]), "never an empty list: \(frames.ideas)")
        XCTAssertFalse(frames.spinner.contains(true), "no spinner")
        XCTAssertEqual(board.counts?.all, 7)

        let after = server.log.count
        await board.setStatusFilter(.planned)
        XCTAssertEqual(board.ideas.map(\.id), ["c", "a"], "the idea that moved shows in its new tab")
        XCTAssertEqual(server.log.count, after, "recent again: nothing sent")
    }

    /// Past the minute, a board that no longer fits one page: "All" is
    /// asked once, then the tab's own first page, with the tab's ideas on
    /// screen meanwhile and no spinner. From then on a tab loads its own.
    @MainActor
    func testPastTheMinuteABoardThatNoLongerFitsOnePageLoadsTheTabsOwnPage() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock, perPage: 6)
        await board.loadInitial()
        XCTAssertFalse(board.hasMore, "six ideas fit one page of six")
        server.update { rows in
            rows.append(.init(id: "g", status: "open", votes: 7, day: 15))
            rows.append(.init(id: "h", status: "open", votes: 0, day: 2))
        }
        clock.advance(.seconds(61))
        let sent = server.log.count
        let (frames, stop) = watch(board)
        defer { stop() }

        await board.setStatusFilter(.open)

        XCTAssertEqual(Array(server.log.dropFirst(sent)), [
            "GET /ideas page=1", "GET /ideas status=open page=1", "POST /votes/batch g,h",
        ])
        XCTAssertEqual(board.ideas.map(\.id), order(server, .open))
        XCTAssertFalse(frames.ideas.contains([]))
        XCTAssertFalse(frames.spinner.contains(true), "the open ideas were on screen")

        let after = server.log.count
        await board.setStatusFilter(.planned)
        XCTAssertEqual(Array(server.log.dropFirst(after)), ["GET /ideas status=planned page=1"], "a long board now")
        XCTAssertEqual(board.ideas.map(\.id), ["c"])
    }

    /// A vote waiting to be sent on an idea of another tab keeps its +1 when
    /// "All", loaded behind a tab past the minute, no longer fits one page
    /// and brings that idea with the server's count; its tab shows it after,
    /// even when its page cannot load.
    @MainActor
    func testAVoteWaitingKeepsItsCountWhenAllNoLongerFitsOnePage() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock, perPage: 6)
        await board.loadInitial()
        let idea = board.ideas.first { $0.id == "c" }!
        server.failNextVote([.failure(.timedOut), .failure(.timedOut)])
        await board.toggleVote(idea)
        XCTAssertEqual(board.voteCount(of: idea), 10, "drawn, waiting to be sent")
        server.update { rows in
            rows.append(.init(id: "g", status: "open", votes: 7, day: 15))
            rows.append(.init(id: "h", status: "open", votes: 0, day: 2))
        }
        clock.advance(.seconds(61))
        let sent = server.log.count

        await board.setStatusFilter(.open)
        XCTAssertEqual(Array(server.log.dropFirst(sent)), [
            "GET /ideas page=1", "GET /ideas status=open page=1", "POST /votes/batch g,h", "POST /votes c",
        ])
        XCTAssertEqual(server.rows.first { $0.id == "c" }?.votes, 9, "the server never got it")
        XCTAssertTrue(board.hasVoted(idea))
        XCTAssertEqual(board.voteCount(of: idea), 10)

        server.failNextIdeas([unavailable, unavailable])
        await board.setStatusFilter(.planned)
        XCTAssertEqual(board.ideas.map(\.id), ["c"])
        XCTAssertNotNil(board.loadErrorMessage)
        XCTAssertTrue(board.hasVoted(idea))
        XCTAssertEqual(board.ideas.first?.voteCount, 10, "the count never goes back")
    }

    /// A vote waiting to be sent on an idea of the tab shown stays cast when
    /// "All" loads, no longer fits one page, and the tab's own page then
    /// cannot load: voted, its count once, and a tap on it counts nothing
    /// more.
    @MainActor
    func testAVoteWaitingInTheTabShownStaysWhenAllLoadsAndTheTabsPageFails() async {
        Feedzzie.config.allowUndoVote = false
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock, perPage: 6)
        await board.loadInitial()
        await board.setStatusFilter(.planned)
        let idea = board.ideas.first { $0.id == "c" }!
        server.failNextVote([.failure(.timedOut), .failure(.timedOut)])
        await board.toggleVote(idea)
        XCTAssertEqual(board.voteCount(of: idea), 10, "drawn, waiting to be sent")
        server.update { rows in
            rows.append(.init(id: "g", status: "open", votes: 7, day: 15))
            rows.append(.init(id: "h", status: "open", votes: 0, day: 2))
        }
        clock.advance(FZRefreshCooldown.interval)
        server.failNextIdeas(of: "planned", [unavailable, unavailable])
        let sent = server.log.count

        await board.refresh()
        XCTAssertEqual(Array(server.log.dropFirst(sent)), [
            "GET /ideas page=1", "GET /ideas status=planned page=1", "GET /ideas status=planned page=1",
        ], "All answers, the planned page fails")
        XCTAssertEqual(board.ideas.map(\.id), ["c"])
        XCTAssertNotNil(board.loadErrorMessage)
        XCTAssertTrue(board.hasVoted(idea), "still cast")
        XCTAssertEqual(board.voteCount(of: idea), 10)

        await board.toggleVote(idea)
        XCTAssertEqual(board.voteCount(of: idea), 10, "a tap counts it once")
        XCTAssertEqual(server.log.filter { $0 == "POST /votes c" }.count, 1, "nothing sent")
    }

    /// On a whole board, ``FeedbackListVM/loadInitial()`` (a pull, "Try
    /// again") asks for "All" whatever tab is shown: one read refreshes every
    /// tab.
    @MainActor
    func testLoadInitialOnAWholeBoardAsksForAllWhateverTheTab() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock)
        await board.loadInitial()
        await board.setStatusFilter(.open)
        let sent = server.log.count

        await board.loadInitial()

        XCTAssertEqual(Array(server.log.dropFirst(sent)), ["GET /ideas page=1"])
        XCTAssertEqual(board.ideas.map(\.id), ["b", "a"])
        XCTAssertEqual(board.statusFilter, .open)
    }

    // MARK: - A1 and A6: a longer board

    /// On a board longer than one page, a tab shows at once the ideas known
    /// in it, in the server's order, then its page; "All", shown before,
    /// comes back as it was left, and from 0.3.8 sends nothing within the
    /// minute. Never an
    /// empty list, never another tab's ideas, and no `votes/batch` for ideas
    /// the board has seen. An idea the server moved to another tab leaves
    /// this one and joins its new one.
    @MainActor
    func testOnALongBoardATabShowsItsKnownIdeasAtOnceThenItsPage() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock, perPage: 3)
        await board.loadInitial()
        XCTAssertEqual(board.ideas.map(\.id), ["c", "b", "a"])
        XCTAssertTrue(board.hasMore)
        let sent = server.log.count
        var (frames, stop) = watch(board)

        await board.setStatusFilter(.open)
        stop()
        XCTAssertEqual(Array(server.log.dropFirst(sent)), ["GET /ideas status=open page=1"], "no votes/batch: both seen")
        XCTAssertEqual(frames.ideas.first, ["b", "a"], "the open ideas known, at once")
        XCTAssertEqual(board.ideas.map(\.id), order(server, .open))
        XCTAssertFalse(frames.ideas.contains([]), "never an empty list: \(frames.ideas)")
        XCTAssertTrue(frames.ideas.allSatisfy { Set($0).isSubset(of: ["a", "b"]) }, "only open ideas: \(frames.ideas)")

        (frames, stop) = watch(board)
        await board.setStatusFilter(nil)
        stop()
        XCTAssertEqual(frames.ideas.first, ["c", "b", "a"], "all the ideas known, at once")
        XCTAssertEqual(board.ideas.map(\.id), ["c", "b", "a"])
        XCTAssertFalse(frames.ideas.contains([]))

        // "a" moves to "Planned" on the server.
        server.update { rows in rows[0].status = "planned" }
        (frames, stop) = watch(board)
        await board.setStatusFilter(.planned)
        XCTAssertEqual(frames.ideas.first, ["c"], "the planned idea known, at once")
        XCTAssertEqual(board.ideas.map(\.id), ["c", "a"], "the answer brings the idea that moved")
        await board.setStatusFilter(.open)
        stop()
        XCTAssertEqual(board.ideas.map(\.id), ["b"])
        XCTAssertFalse(frames.ideas.dropFirst(2).contains { $0.contains("a") }, "it left the open tab: \(frames.ideas)")
    }

    /// A tab with no idea known on a long board shows the spinner, with no
    /// row, until its page arrives; only its new idea is asked about.
    @MainActor
    func testATabWithNoIdeaKnownShowsTheSpinnerUntilItsPage() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock, perPage: 3)
        await board.loadInitial()
        let sent = server.log.count
        let (frames, stop) = watch(board)
        defer { stop() }

        await board.setStatusFilter(.shipped)

        XCTAssertEqual(Array(server.log.dropFirst(sent)), ["GET /ideas status=shipped page=1", "POST /votes/batch e"])
        XCTAssertEqual(frames.ideas.first, [], "no shipped idea known: no row")
        XCTAssertEqual(frames.spinner.first(where: { $0 }), true, "the spinner while it loads")
        XCTAssertEqual(board.ideas.map(\.id), ["e"])
        XCTAssertFalse(board.isLoadingInitial)
    }

    /// The page of the tab before, which arrives after a new one was chosen,
    /// is dropped: the board shows the new tab's ideas, and nothing of the
    /// late page, not even a question about its votes.
    @MainActor
    func testALatePageOfTheTabBeforeIsDropped() async throws {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock, perPage: 3, waits: true)
        await board.loadInitial()
        server.failNextIdeas([waitThenAnswer])

        let shipped = Task { await board.setStatusFilter(.shipped) }
        try await waitFor("GET /ideas status=shipped page=1", on: server)
        await board.setStatusFilter(.planned)
        XCTAssertEqual(board.ideas.map(\.id), ["c"])
        await shipped.value

        XCTAssertEqual(server.log.filter { $0 == "GET /ideas status=shipped page=1" }.count, 2, "the late page did arrive")
        XCTAssertEqual(board.statusFilter, .planned)
        XCTAssertEqual(board.ideas.map(\.id), ["c"], "only the planned tab's ideas")
        XCTAssertFalse(server.log.contains("POST /votes/batch e"), "nothing of the late page")
        XCTAssertFalse(board.isLoadingInitial)
    }

    // MARK: - A5: a new tab asks for no next page

    /// A board scrolled to its second page: while a new tab's page loads, the
    /// rows on screen ask for no next page, so no `page=2` of the tab before
    /// and none of the new one before its first page arrives.
    @MainActor
    func testATabChangeAsksForNoNextPageWhileItsPageLoads() async throws {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock, perPage: 3, waits: true)
        await board.loadInitial()
        await board.loadMore()
        XCTAssertEqual(board.ideas.map(\.id), ["c", "b", "a", "e", "f", "d"])
        let sent = server.log.count
        server.failNextIdeas([waitThenAnswer])

        let open = Task { await board.setStatusFilter(.open) }
        try await waitFor("GET /ideas status=open page=1", on: server)
        XCTAssertFalse(board.hasMore)
        XCTAssertFalse(board.ideas.contains { board.shouldLoadMore(after: $0) })
        await board.loadMore()
        await board.loadMoreIfLastIdeaIsHidden()
        await open.value

        XCTAssertEqual(Array(server.log.dropFirst(sent)), ["GET /ideas status=open page=1", "GET /ideas status=open page=1"])
        XCTAssertEqual(board.ideas.map(\.id), ["b", "a"])
    }

    // MARK: - A4: a load that fails

    /// A tab whose page cannot load (a 503 twice, a lost connection) keeps
    /// its own ideas with the notice; a tab with none says why with "Try
    /// again", which asks for it. Never another tab's ideas, and not the
    /// saved copy once the board has loaded.
    @MainActor
    func testATabThatCannotLoadKeepsItsOwnIdeasWithTheNotice() async {
        let failures: [(String, [MockResponse], String)] = [
            ("503 twice", [unavailable, unavailable], "feedzzie.list.loadError.unavailable"),
            ("lost connection", [.failure(.networkConnectionLost), .failure(.networkConnectionLost)], "feedzzie.list.loadError.connection"),
        ]
        for (name, failure, message) in failures {
            let clock = TestClock()
            let server = serve()
            let board = makeBoard(clock, perPage: 3)
            await board.loadInitial()
            let (frames, stop) = watch(board)

            server.failNextIdeas(failure)
            await board.setStatusFilter(.open)
            XCTAssertEqual(board.ideas.map(\.id), ["b", "a"], "\(name): the open ideas known")
            XCTAssertEqual(board.loadErrorMessage, FZStrings.string(message), name)
            XCTAssertNil(board.savedCopyDate, name)

            server.failNextIdeas(failure)
            await board.setStatusFilter(.shipped)
            stop()
            XCTAssertEqual(board.ideas, [], "\(name): no shipped idea known, and none of another tab")
            XCTAssertEqual(board.loadErrorMessage, FZStrings.string(message), name)
            XCTAssertNil(board.savedCopyDate, "\(name): not the saved copy")
            XCTAssertTrue(
                frames.ideas.allSatisfy { Set($0).isSubset(of: ["a", "b"]) },
                "\(name): only the open tab's ideas, then none: \(frames.ideas)"
            )

            await board.retryLoad()
            XCTAssertEqual(server.log.last { $0.hasPrefix("GET") }, "GET /ideas status=shipped page=1", name)
            XCTAssertEqual(board.ideas.map(\.id), ["e"], name)
            XCTAssertNil(board.loadErrorMessage, name)
        }
    }

    /// A whole board whose load behind a tab fails past the minute keeps the
    /// tab's ideas with the notice and no spinner; the next tab tries again.
    @MainActor
    func testAWholeBoardThatCannotRefreshKeepsTheTabsIdeasWithTheNotice() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock)
        await board.loadInitial()
        clock.advance(.seconds(61))
        let (frames, stop) = watch(board)
        defer { stop() }

        server.failNextIdeas([unavailable, unavailable])
        await board.setStatusFilter(.open)
        XCTAssertEqual(board.ideas.map(\.id), ["b", "a"])
        XCTAssertEqual(board.loadErrorMessage, FZStrings.string("feedzzie.list.loadError.unavailable"))
        XCTAssertFalse(frames.spinner.contains(true))

        let sent = server.log.count
        await board.setStatusFilter(.planned)
        XCTAssertEqual(Array(server.log.dropFirst(sent)), ["GET /ideas page=1"], "still past the minute")
        XCTAssertEqual(board.ideas.map(\.id), ["c"])
        XCTAssertNil(board.loadErrorMessage)
        XCTAssertFalse(frames.ideas.contains([]))
    }

    /// A load that fails changes nothing of the minute: within it a tab
    /// still sends nothing and keeps the notice, and so does a return.
    @MainActor
    func testAFailedPullDoesNotMakeEveryTabAskAgain() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock)
        await board.loadInitial()
        clock.advance(FZRefreshCooldown.interval)
        server.failNextIdeas([unavailable, unavailable])
        await board.refresh()
        XCTAssertNotNil(board.loadErrorMessage)
        let sent = server.log.count

        await board.setStatusFilter(.open)
        await board.loadUnlessRecent()

        XCTAssertEqual(server.log.count, sent)
        XCTAssertEqual(board.ideas.map(\.id), ["b", "a"])
        XCTAssertNotNil(board.loadErrorMessage, "the notice stays, with \"Try again\"")
    }

    // MARK: - A3: votes and new ideas

    /// A vote cast on "All" stays when the tab changes and comes back, on a
    /// whole board (nothing sent) and on a long one (the pages count it):
    /// its count never goes back, and it is never asked about again.
    @MainActor
    func testAVoteStaysWhenTheTabChangesAndComesBack() async {
        for perPage in [20, 3] {
            let clock = TestClock()
            let server = serve()
            let board = makeBoard(clock, perPage: perPage)
            await board.loadInitial()
            let idea = board.ideas.first { $0.id == "b" }!
            let (frames, stop) = watch(board, counting: ["b"])

            await board.toggleVote(idea)
            let sent = server.log.count
            await board.setStatusFilter(.open)
            XCTAssertEqual(board.ideas.first { $0.id == "b" }?.voteCount, 6, "\(perPage): open")
            XCTAssertTrue(board.hasVoted(idea), "\(perPage): open")
            await board.setStatusFilter(nil)
            stop()

            XCTAssertEqual(board.ideas.first { $0.id == "b" }?.voteCount, 6, "\(perPage): back on All")
            XCTAssertTrue(board.hasVoted(idea), "\(perPage): back on All")
            XCTAssertEqual(board.voteCount(of: idea), 6, "\(perPage)")
            XCTAssertEqual(frames.counts["b"]?.first, 6, "\(perPage): the vote at once")
            XCTAssertTrue(frames.counts["b"]?.allSatisfy { $0 == 6 } ?? false, "\(perPage): never back: \(frames.counts)")
            XCTAssertFalse(server.log.dropFirst(sent).contains { $0.hasPrefix("POST /votes/batch") }, "\(perPage): never asked again")
            if perPage == 20 {
                XCTAssertEqual(server.log.count, sent, "a whole board sends nothing")
            }
        }
    }

    /// A vote on its way when a tab's page arrives without it keeps its
    /// count: the page was read before the server counted it.
    @MainActor
    func testAVoteOnItsWayKeepsItsCountWhenATabLoads() async throws {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock, perPage: 3, waits: true)
        await board.loadInitial()
        let idea = board.ideas.first { $0.id == "b" }!
        let (frames, stop) = watch(board, counting: ["b"])
        defer { stop() }
        server.failNextVote([waitThenAnswer])

        let voting = Task { await board.toggleVote(idea) }
        try await waitFor("POST /votes b", on: server)
        await board.setStatusFilter(.open)
        XCTAssertEqual(board.ideas.first { $0.id == "b" }?.voteCount, 6, "the vote on its way")
        await voting.value

        XCTAssertEqual(server.rows.first { $0.id == "b" }?.votes, 6, "the server counted it")
        XCTAssertEqual(board.voteCount(of: idea), 6)
        XCTAssertTrue(board.hasVoted(idea))
        XCTAssertTrue(frames.counts["b"]?.allSatisfy { $0 == 6 } ?? false, "never back: \(frames.counts)")
    }

    /// A vote that ends while a tab's page loads keeps its count when the
    /// page arrives without it: the server read the page before it took the
    /// vote.
    @MainActor
    func testAVoteThatEndsWhileATabLoadsKeepsItsCount() async throws {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock, perPage: 3, waits: true)
        await board.loadInitial()
        let idea = board.ideas.first { $0.id == "b" }!
        server.answerNextIdeasLate()

        let open = Task { await board.setStatusFilter(.open) }
        try await waitFor("GET /ideas status=open page=1", on: server)
        await board.toggleVote(idea)
        XCTAssertEqual(server.rows.first { $0.id == "b" }?.votes, 6, "the server took it")
        let (frames, stop) = watch(board, counting: ["b"])
        defer { stop() }
        await open.value

        XCTAssertEqual(server.log.filter { $0 == "GET /ideas status=open page=1" }.count, 2, "the page came late")
        XCTAssertEqual(board.ideas.map(\.id), ["b", "a"])
        XCTAssertEqual(board.ideas.first { $0.id == "b" }?.voteCount, 6)
        XCTAssertEqual(board.voteCount(of: idea), 6)
        XCTAssertTrue(board.hasVoted(idea))
        XCTAssertFalse(frames.counts["b", default: []].contains(5), "never back: \(frames.counts)")
    }

    /// A vote cast with no connection on an idea of another tab, sent again
    /// when the board loads behind a tab, shows in its own tab: voted and
    /// counted once, with no request.
    @MainActor
    func testAVoteSentAgainShowsInEveryTab() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock)
        await board.loadInitial()
        let idea = board.ideas.first { $0.id == "c" }!
        server.failNextVote([.failure(.timedOut)])
        await board.toggleVote(idea)
        XCTAssertTrue(board.hasVoted(idea))
        XCTAssertEqual(board.voteCount(of: idea), 10, "drawn, waiting to be sent")
        await board.setStatusFilter(.open)

        clock.advance(FZRefreshCooldown.interval)
        await board.refresh()
        XCTAssertEqual(server.rows.first { $0.id == "c" }?.votes, 10, "sent again")
        XCTAssertEqual(server.log.filter { $0 == "POST /votes c" }.count, 2)
        let sent = server.log.count

        await board.setStatusFilter(.planned)
        XCTAssertEqual(server.log.count, sent, "within the minute: nothing sent")
        XCTAssertEqual(board.ideas.map(\.id), ["c"])
        XCTAssertTrue(board.hasVoted(idea), "the vote sent again")
        XCTAssertEqual(board.ideas.first?.voteCount, 10, "counted once")
    }

    /// On a long board, a re-send the board does not drive (the one `/config`
    /// starts) that gives the server the vote of an idea of another tab while
    /// a tab loads sends no other read and keeps that idea's flag: it shows
    /// voted on coming back, even when "All" cannot load.
    @MainActor
    func testAVoteSentAgainOutsideTheBoardKeepsAnotherTabsFlag() async throws {
        let clock = TestClock()
        let server = serve()
        let unsent = UnsentWritesStore(defaults: nil)
        let board = makeBoard(clock, perPage: 3, unsent: unsent)
        await board.loadInitial()
        let idea = board.ideas.first { $0.id == "c" }!
        await board.toggleVote(idea)
        XCTAssertTrue(board.hasVoted(idea))

        // A vote of "c" that waited on the device, which the server already
        // has, is sent again with no board while the open tab loads.
        unsent.saveVote(ideaID: "c", voted: true)
        server.failNextVote([waitThenAnswer])
        let records = FZIdeaRecords(
            moderation: BoardModerationStore(defaults: nil),
            sent: SentIdeaStore(defaults: nil),
            pending: PendingIdeaStore(defaults: nil)
        )
        let client = makeClient(waits: true)
        let configResend = Task { await unsent.resend(using: client, anonymousID: "anon-1", records: records) }
        try await waitUntil("the re-send runs") { unsent.isResending }
        let sent = server.log.count

        await board.setStatusFilter(.open)
        await configResend.value

        XCTAssertEqual(unsent.votesTakenOutsideBoard(after: 0), ["c"], "taken outside the board")
        XCTAssertEqual(server.rows.first { $0.id == "c" }?.votes, 10, "counted once")
        // The voted idea "c", which the open tab does not list, is asked about
        // by id for "Notifications" (0.4.0); no page is read again.
        XCTAssertEqual(
            server.log.dropFirst(sent).filter { $0.hasPrefix("GET") },
            ["GET /ideas status=open page=1", "GET /ideas ids=c"],
            "no other read"
        )
        XCTAssertEqual(board.ideas.map(\.id), ["b", "a"])
        XCTAssertTrue(board.hasVoted(idea), "the flag of the other tab's idea stays")

        // Past the minute, so "All" loads again and fails. Until 0.3.7 every
        // return to a tab of a long board loaded it; from 0.3.8 one within
        // the minute sends nothing.
        clock.advance(.seconds(61))
        server.failNextIdeas([unavailable, unavailable])
        await board.setStatusFilter(nil)
        XCTAssertEqual(board.ideas.map(\.id), ["c", "b", "a"])
        XCTAssertNotNil(board.loadErrorMessage)
        XCTAssertTrue(board.hasVoted(idea), "voted on coming back")
        XCTAssertEqual(board.voteCount(of: idea), 10)
    }

    /// On a long board, a vote whose request reached the server but lost its
    /// answer is drawn and sent again from another tab; the 409 it gets keeps
    /// the count drawn, which is the server's, and coming back to "All" while
    /// its page cannot load shows it.
    @MainActor
    func testAVoteDrawnInAnotherTabKeepsItsCountWhenItsResendGetsA409() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock, perPage: 3)
        await board.loadInitial()
        let idea = board.ideas.first { $0.id == "c" }!
        server.loseNextVoteAnswer(.failure(.timedOut))
        await board.toggleVote(idea)
        XCTAssertEqual(server.rows.first { $0.id == "c" }?.votes, 10, "the server took it; its answer was lost")
        XCTAssertEqual(board.voteCount(of: idea), 10, "drawn, waiting to be sent")

        await board.setStatusFilter(.open)
        XCTAssertEqual(server.log.filter { $0 == "POST /votes c" }.count, 2, "sent again, a 409")
        XCTAssertEqual(board.voteCount(of: idea), 10)

        // Past the minute, so "All" loads again and fails. Until 0.3.7 every
        // return to a tab of a long board loaded it; from 0.3.8 one within
        // the minute sends nothing.
        clock.advance(.seconds(61))
        server.failNextIdeas([unavailable, unavailable])
        await board.setStatusFilter(nil)
        XCTAssertEqual(board.ideas.map(\.id), ["c", "b", "a"])
        XCTAssertNotNil(board.loadErrorMessage)
        XCTAssertTrue(board.hasVoted(idea))
        XCTAssertEqual(board.ideas.first?.voteCount, 10, "the count never goes back")
        XCTAssertEqual(server.rows.first { $0.id == "c" }?.votes, 10, "counted once")
    }

    /// A vote drawn in one order, still waiting to be sent, keeps its +1 when
    /// a next page of another order brings its idea with the server's count.
    @MainActor
    func testANextPageKeepsAVoteDrawnInAnotherOrder() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock, perPage: 3)
        await board.loadInitial()
        await board.setSort(.recent)
        XCTAssertEqual(board.ideas.map(\.id), ["e", "c", "b"])
        let idea = board.ideas.first { $0.id == "e" }!
        server.failNextVote([.failure(.timedOut), .failure(.timedOut)])
        await board.toggleVote(idea)
        XCTAssertEqual(board.voteCount(of: idea), 4, "drawn, waiting to be sent")

        // Past the minute, so "Most voted" loads its first page again and the
        // vote is sent again. Until 0.3.7 every return to an order of a long
        // board loaded it; from 0.3.8 one within the minute sends nothing.
        clock.advance(.seconds(61))
        await board.setSort(.top)
        XCTAssertEqual(server.log.filter { $0 == "POST /votes e" }.count, 2, "sent again, no answer")
        XCTAssertEqual(board.ideas.map(\.id), ["c", "b", "a"])
        await board.loadMore()

        XCTAssertEqual(board.ideas.map(\.id), ["c", "b", "a", "e", "f", "d"])
        XCTAssertEqual(server.rows.first { $0.id == "e" }?.votes, 3, "the server never got it")
        XCTAssertTrue(board.hasVoted(idea))
        XCTAssertEqual(board.ideas.first { $0.id == "e" }?.voteCount, 4, "its +1 stays")
        XCTAssertEqual(board.voteCount(of: idea), 4)
    }

    /// An idea sent from the board shows on "All" at once, then in its tab
    /// and in each order where the server puts it, with no request.
    @MainActor
    func testANewIdeaJoinsItsTabsAndOrders() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock)
        await board.loadInitial()

        let created = await board.submitIdea(title: "Widgets", description: nil, email: nil)
        XCTAssertEqual(created?.id, "new-1")
        XCTAssertEqual(board.ideas.first?.id, "new-1", "on top of All at once")
        XCTAssertEqual(board.counts?.all, 7)
        let sent = server.log.count

        await board.setStatusFilter(.open)
        XCTAssertEqual(board.ideas.map(\.id), order(server, .open))
        XCTAssertEqual(board.ideas.map(\.id), ["b", "a", "new-1"])
        await board.setSort(.recent)
        XCTAssertEqual(board.ideas.map(\.id), order(server, .open, .recent))
        XCTAssertEqual(board.ideas.first?.id, "new-1")
        XCTAssertEqual(server.log.count, sent, "nothing sent")
    }

    /// Ideas reported and those of an author blocked on this device stay off
    /// every tab of a whole board, and a tab left with none shows its empty
    /// state with no request and no spinner.
    @MainActor
    func testHiddenAndBlockedIdeasStayOffEveryTab() async {
        let clock = TestClock()
        let server = serve()
        let moderation = BoardModerationStore(defaults: nil)
        let board = makeBoard(clock, moderation: moderation)
        await board.loadInitial()
        moderation.blockAuthor(of: board.ideas.first { $0.id == "b" }!)
        moderation.hide(board.ideas.first { $0.id == "e" }!)
        let sent = server.log.count

        let statuses: [IdeaStatus?] = [nil] + IdeaStatus.flow
        for status in statuses {
            await board.setStatusFilter(status)
            let expected = order(server, status).filter { $0 != "b" && $0 != "e" }
            XCTAssertEqual(moderation.visible(board.ideas).map(\.id), expected, status?.rawValue ?? "all")
        }
        XCTAssertEqual(board.statusFilter, .shipped)
        XCTAssertTrue(moderation.visible(board.ideas).isEmpty)
        await board.loadMoreIfLastIdeaIsHidden()
        XCTAssertFalse(board.isLoadingInitial)
        XCTAssertEqual(server.log.count, sent, "no request, no page past the hidden ideas")
    }

    // MARK: - B: coming back to the board

    /// Coming back to the board (its `.task`) a few seconds after its load
    /// sends nothing, nor at 59 s; at 61 s it sends one read. On a whole board
    /// that read is "All", behind the ideas, with no spinner.
    @MainActor
    func testComingBackWithinTheMinuteSendsNothing() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock)
        await board.loadUnlessRecent()
        XCTAssertEqual(server.log, ["GET /ideas page=1", "POST /votes/batch a,b,c,d,e,f"], "the first opening loads")
        await board.setStatusFilter(.shipped)
        let sent = server.log.count
        let (frames, stop) = watch(board)
        defer { stop() }

        clock.advance(.seconds(5))
        await board.loadUnlessRecent()
        clock.advance(.seconds(54))
        await board.loadUnlessRecent()
        XCTAssertEqual(server.log.count, sent, "0 requests within the minute")

        clock.advance(.seconds(2))
        await board.loadUnlessRecent()
        XCTAssertEqual(Array(server.log.dropFirst(sent)), ["GET /ideas page=1"], "1 request at 61 s")
        XCTAssertEqual(board.ideas.map(\.id), ["e"])
        XCTAssertFalse(frames.spinner.contains(true), "behind the ideas")
    }

    /// On a long board a return within the minute keeps the pages loaded; at
    /// 61 s it loads the first page once, as 0.3.4 did on every return, and
    /// from 0.3.8 keeps the pages after it: until 0.3.7 the list went back to
    /// the first page alone.
    @MainActor
    func testComingBackToALongBoardKeepsItsPagesWithinTheMinute() async {
        let clock = TestClock()
        let server = serve()
        let board = makeBoard(clock, perPage: 3)
        await board.loadInitial()
        await board.loadMore()
        let sent = server.log.count

        clock.advance(.seconds(30))
        await board.loadUnlessRecent()
        XCTAssertEqual(server.log.count, sent)
        XCTAssertEqual(board.ideas.count, 6, "both pages stay")

        clock.advance(.seconds(31))
        await board.loadUnlessRecent()
        XCTAssertEqual(Array(server.log.dropFirst(sent)), ["GET /ideas page=1"])
        XCTAssertEqual(board.ideas.map(\.id), ["c", "b", "a", "e", "f", "d"], "both pages stay")
    }

    // MARK: - 0.3.8: each tab of a long board keeps its pages

    /// Ten ideas, `i01` to `i10`, from 100 votes down to 10; the odd ones
    /// open, the even ones planned. In pages of 3, "All" has four pages and
    /// "Open" two.
    private static let tenIdeas: [FakeBoard.Row] = (1...10).map { number in
        .init(
            id: String(format: "i%02d", number),
            status: number.isMultiple(of: 2) ? "planned" : "open",
            votes: 110 - number * 10,
            day: number
        )
    }

    /// The ids `i01`… of `numbers`.
    private func ids(_ numbers: [Int]) -> [String] {
        numbers.map { String(format: "i%02d", $0) }
    }

    /// The reads of ideas the server received after its first `sent` requests.
    private func reads(_ server: FakeBoard, after sent: Int) -> [String] {
        server.log.dropFirst(sent).filter { $0.hasPrefix("GET") }
    }

    /// Coming back to a tab within the minute of its first page shows its
    /// pages again at once, with no request, and scrolling on asks for the
    /// page after the last one loaded: `page=3`, not `page=2`. Until 0.3.7 the
    /// tab loaded its first page again and kept it alone, so scrolling asked
    /// for `page=2` once more.
    @MainActor
    func testComingBackToATabWithinTheMinuteResumesOnItsNextPage() async {
        let clock = TestClock()
        let server = serve(Self.tenIdeas)
        let board = makeBoard(clock, perPage: 3)
        await board.loadInitial()
        await board.loadMore()
        XCTAssertEqual(board.ideas.map(\.id), ids(Array(1...6)))
        await board.setStatusFilter(.open)
        await board.loadMore()
        XCTAssertEqual(board.ideas.map(\.id), ids([1, 3, 5, 7, 9]))
        XCTAssertFalse(board.hasMore)
        let sent = server.log.count
        clock.advance(.seconds(30))
        let (frames, stop) = watch(board)
        defer { stop() }

        await board.setStatusFilter(nil)
        XCTAssertEqual(server.log.count, sent, "0 requests within the minute")
        XCTAssertEqual(frames.ideas, [ids(Array(1...6))], "both pages at once, in one frame")
        XCTAssertTrue(board.hasMore)
        XCTAssertFalse(frames.spinner.contains(true))

        await board.loadMore()
        XCTAssertEqual(reads(server, after: sent), ["GET /ideas page=3"], "the next page, not a repeat")
        XCTAssertEqual(board.ideas.map(\.id), ids(Array(1...9)))

        await board.setStatusFilter(.open)
        XCTAssertEqual(board.ideas.map(\.id), ids([1, 3, 5, 7, 9]), "Open's two pages")
        XCTAssertFalse(board.hasMore)
        await board.loadMore()
        await board.setStatusFilter(nil)
        XCTAssertEqual(board.ideas.map(\.id), ids(Array(1...9)), "All's three pages")
        XCTAssertEqual(reads(server, after: sent), ["GET /ideas page=3"], "nothing more")
    }

    /// Coming back to the board past the minute (from an idea) loads its
    /// first page behind the ideas, which takes its place at their top in
    /// the server's new order, and keeps the pages after it: never fewer
    /// rows, no spinner, so the list does not jump. Scrolling on asks for the
    /// fourth page. Until 0.3.7 the list went back to the first page alone.
    @MainActor
    func testPastTheMinuteAReturnRefreshesTheFirstPageAndKeepsThePagesAfterIt() async {
        let clock = TestClock()
        let server = serve(Self.tenIdeas)
        let board = makeBoard(clock, perPage: 3)
        await board.loadUnlessRecent()
        await board.loadMore()
        await board.loadMore()
        XCTAssertEqual(board.ideas.map(\.id), ids(Array(1...9)))
        // "i05" gets the most votes on the server.
        server.update { rows in rows[4].votes = 1000 }
        clock.advance(.seconds(61))
        let sent = server.log.count
        let (frames, stop) = watch(board)
        defer { stop() }

        await board.loadUnlessRecent()
        XCTAssertEqual(Array(server.log.dropFirst(sent)), ["GET /ideas page=1"], "one read, no votes/batch: all seen")
        XCTAssertEqual(board.ideas.map(\.id), ids([5, 1, 2, 3, 4, 6, 7, 8, 9]))
        XCTAssertEqual(board.ideas.map(\.id), Array(order(server, nil).prefix(9)), "the server's order")
        XCTAssertEqual(board.ideas.first?.voteCount, 1000)
        XCTAssertTrue(frames.ideas.allSatisfy { $0.count == 9 }, "never trimmed: \(frames.ideas)")
        XCTAssertFalse(frames.spinner.contains(true), "behind the ideas")
        XCTAssertTrue(board.hasMore)

        await board.loadMore()
        XCTAssertEqual(reads(server, after: sent), ["GET /ideas page=1", "GET /ideas page=4"])
        XCTAssertEqual(board.ideas.map(\.id), order(server, nil))
        XCTAssertFalse(board.hasMore)

        let after = server.log.count
        clock.advance(.seconds(30))
        await board.loadUnlessRecent()
        XCTAssertEqual(server.log.count, after, "the refresh starts the tab's minute again")
    }

    /// A tab whose first page is older than a minute comes back with its
    /// pages at once, then its first page loads behind them, keeping the
    /// pages after it; a full reload (a pull) keeps the first page alone.
    @MainActor
    func testPastTheMinuteATabComesBackWithItsPagesThenItsFirstPage() async {
        let clock = TestClock()
        let server = serve(Self.tenIdeas)
        let board = makeBoard(clock, perPage: 3)
        await board.loadInitial()
        await board.loadMore()
        await board.setStatusFilter(.open)
        clock.advance(.seconds(61))
        let sent = server.log.count
        let (frames, stop) = watch(board)
        defer { stop() }

        await board.setStatusFilter(nil)
        XCTAssertEqual(Array(server.log.dropFirst(sent)), ["GET /ideas page=1"])
        XCTAssertEqual(frames.ideas.first, ids(Array(1...6)), "its pages at once")
        XCTAssertTrue(frames.ideas.allSatisfy { $0 == ids(Array(1...6)) }, "never trimmed: \(frames.ideas)")
        XCTAssertFalse(frames.spinner.contains(true))
        await board.loadMore()
        XCTAssertEqual(reads(server, after: sent).last, "GET /ideas page=3")

        // A pull starts the tab again from its first page.
        clock.advance(FZRefreshCooldown.interval)
        await board.refresh()
        XCTAssertEqual(board.ideas.map(\.id), ids([1, 2, 3]))
        await board.loadMore()
        XCTAssertEqual(reads(server, after: sent).last, "GET /ideas page=2")
    }

    /// A vote cast in one tab shows in every tab and order the board keeps,
    /// with no request: their rows are the board's one copy of each idea.
    @MainActor
    func testAVoteShowsInEveryTabTheBoardKeeps() async {
        let clock = TestClock()
        let server = serve(Self.tenIdeas)
        let board = makeBoard(clock, perPage: 3)
        await board.loadInitial()
        await board.setSort(.recent)
        await board.loadMore()
        await board.loadMore()
        XCTAssertTrue(board.ideas.contains { $0.id == "i03" }, "on the third page of the most recent")
        await board.setSort(.top)
        await board.setStatusFilter(.open)
        let idea = board.ideas.first { $0.id == "i03" }!
        XCTAssertEqual(idea.voteCount, 80)
        await board.toggleVote(idea)
        let sent = server.log.count

        // The sort first, then the tab: every step is a tab and order shown.
        for (status, sort) in [(nil, IdeaSort.top), (nil, .recent), (.open, .top)] as [(IdeaStatus?, IdeaSort)] {
            await board.setSort(sort)
            await board.setStatusFilter(status)
            let shown = board.ideas.first { $0.id == "i03" }
            XCTAssertEqual(shown?.voteCount, 81, "\(String(describing: status)) \(sort)")
            XCTAssertTrue(board.hasVoted(idea))
        }
        XCTAssertEqual(server.log.count, sent, "nothing sent")
        XCTAssertEqual(server.rows.first { $0.id == "i03" }?.votes, 81, "counted once")
    }

    /// The first page of a tab past the minute that arrives after another
    /// tab was chosen is dropped: the board shows the other tab, and the
    /// late page does not count as the tab's load, which loads again next
    /// time, its pages on screen meanwhile.
    @MainActor
    func testALateFirstPageOfATabPastTheMinuteIsDropped() async throws {
        let clock = TestClock()
        let server = serve(Self.tenIdeas)
        let board = makeBoard(clock, perPage: 3, waits: true)
        await board.loadInitial()
        await board.loadMore()
        await board.setStatusFilter(.open)
        await board.loadMore()
        await board.setStatusFilter(nil)
        clock.advance(.seconds(61))
        let openReads = { server.log.filter { $0 == "GET /ideas status=open page=1" }.count }
        server.failNextIdeas([waitThenAnswer])

        let open = Task { await board.setStatusFilter(.open) }
        try await waitUntil("Open asked") { openReads() == 2 }
        XCTAssertEqual(board.ideas.map(\.id), ids([1, 3, 5, 7, 9]), "its pages at once")
        let (frames, stop) = watch(board)
        defer { stop() }
        await board.setStatusFilter(nil)
        await open.value

        XCTAssertEqual(openReads(), 3, "the late page did arrive")
        XCTAssertEqual(board.statusFilter, nil)
        XCTAssertEqual(board.ideas.map(\.id), ids(Array(1...6)))
        XCTAssertTrue(frames.ideas.allSatisfy { $0 == ids(Array(1...6)) }, "nothing of the late page: \(frames.ideas)")

        await board.setStatusFilter(.open)
        XCTAssertEqual(openReads(), 4, "Open is still past its minute")
        XCTAssertEqual(board.ideas.map(\.id), ids([1, 3, 5, 7, 9]))
    }

    /// A page past the end of a board that shrank on the server: a 500 keeps
    /// the ideas with the notice, and the tab, left and found again, asks for
    /// that same page; an empty list ends the tab, which then asks for
    /// nothing more.
    @MainActor
    func testAPagePastTheEndWithA500AndWithAnEmptyList() async {
        let clock = TestClock()
        let server = serve(Self.tenIdeas)
        let board = makeBoard(clock, perPage: 3)
        await board.loadInitial()
        await board.loadMore()
        XCTAssertEqual(board.ideas.map(\.id), ids(Array(1...6)))
        server.update { rows in rows.removeLast(4) }
        let failure = MockResponse.json(statusCode: 500, string: #"{ "error": "boom" }"#)
        server.failNextIdeas([failure, failure])
        let sent = server.log.count

        await board.loadMore()
        XCTAssertEqual(reads(server, after: sent), ["GET /ideas page=3", "GET /ideas page=3"], "sent once more, then given up")
        XCTAssertEqual(board.ideas.map(\.id), ids(Array(1...6)), "the ideas stay")
        XCTAssertEqual(board.loadErrorMessage, FZStrings.string("feedzzie.list.loadError.unavailable"))
        XCTAssertTrue(board.hasMore)

        await board.setStatusFilter(.open)
        await board.setStatusFilter(nil)
        XCTAssertNil(board.loadErrorMessage, "no notice: nothing failed since")
        XCTAssertTrue(board.hasMore)
        await board.loadMore()
        XCTAssertEqual(reads(server, after: sent).last, "GET /ideas page=3", "the same page again")
        XCTAssertEqual(board.ideas.map(\.id), ids(Array(1...6)), "an empty list adds nothing")
        XCTAssertNil(board.loadErrorMessage)
        XCTAssertFalse(board.hasMore, "the tab ends")
        let after = server.log.count

        await board.setStatusFilter(.open)
        await board.setStatusFilter(nil)
        XCTAssertFalse(board.hasMore)
        await board.loadMore()
        XCTAssertEqual(server.log.count, after, "nothing more to ask for")
    }

    /// The entries of the tabs: a full load keeps the first page alone; a
    /// refresh puts the new first page on top, keeps the pages after it,
    /// each id once, and ends the tab when the first page says no more
    /// remain; a new idea joins every tab of its status, first.
    @MainActor
    func testTheTabCacheKeepsThePagesAfterARefresh() {
        let clock = TestClock()
        var tabs = FZBoardTabCache(now: { clock.now })
        let all = FZBoardTabCache.Key(status: nil, sort: .top)
        let open = FZBoardTabCache.Key(status: .open, sort: .recent)
        XCTAssertNil(tabs.entry(for: all))
        XCTAssertFalse(tabs.isRecent(all))

        tabs.storeFirstPage(["a", "b", "c"], hasMore: true, of: all)
        tabs.update(all, ids: ["a", "b", "c", "d", "e", "f"], hasMore: true, nextPage: 3)
        tabs.storeFirstPage(["a"], hasMore: false, of: open)
        XCTAssertTrue(tabs.isRecent(all))
        clock.advance(.seconds(60))
        XCTAssertFalse(tabs.isRecent(all))

        var entry = tabs.refreshFirstPage(["d", "a", "b"], hasMore: true, of: all)
        XCTAssertEqual(entry.ids, ["d", "a", "b", "c", "e", "f"])
        XCTAssertEqual(entry.nextPage, 3)
        XCTAssertTrue(entry.hasMore)
        XCTAssertTrue(tabs.isRecent(all))

        tabs.insertFirst("new", status: .open)
        XCTAssertEqual(tabs.entry(for: all)?.ids.first, "new")
        XCTAssertEqual(tabs.entry(for: open)?.ids, ["new", "a"])
        tabs.insertFirst("p", status: .planned)
        XCTAssertEqual(tabs.entry(for: open)?.ids, ["new", "a"], "not an open idea")

        entry = tabs.refreshFirstPage(["d", "a"], hasMore: false, of: all)
        XCTAssertEqual(entry.ids, ["d", "a"], "the first page is the whole tab")
        XCTAssertEqual(entry.nextPage, 2)
        XCTAssertFalse(entry.hasMore)

        entry = tabs.storeFirstPage(["x"], hasMore: true, of: all)
        XCTAssertEqual(entry, tabs.entry(for: all))
        XCTAssertEqual(entry.ids, ["x"])
        tabs.removeAll()
        XCTAssertNil(tabs.entry(for: all))
        XCTAssertNil(tabs.entry(for: open))
    }

    // MARK: - The minute

    /// The minute counts on the board's clock: recent before 60 s, not at
    /// 60 s, and never before a first load. A pull keeps its 10 s.
    @MainActor
    func testTheMinuteIsSixtySecondsOnTheContinuousClock() {
        let clock = TestClock()
        var freshness = FZBoardFreshness(now: { clock.now })
        XCTAssertFalse(freshness.isRecent, "no load yet")
        freshness.recordSuccess()
        XCTAssertTrue(freshness.isRecent)
        clock.advance(.milliseconds(59_999))
        XCTAssertTrue(freshness.isRecent)
        clock.advance(.milliseconds(1))
        XCTAssertFalse(freshness.isRecent)
        XCTAssertEqual(FZBoardFreshness.interval, .seconds(60))
        XCTAssertEqual(FZRefreshCooldown.interval, .seconds(10))
    }
}

/// A board server with state, as feedzzie.com answers the widget: `GET /ideas`
/// filters by `status`, orders by `vote_count` or, with `sort=recent`, by
/// `created_at`, each descending and then by the greater id, cuts `page` of
/// `per_page` and sends every status's `counts`; `POST /votes/batch` says
/// which of the ideas asked about this person voted on; `POST /votes` counts a
/// vote once (409 after); `POST /ideas` creates a public open idea. The next
/// answers of `GET /ideas` or `POST /votes` can be failures instead, and the
/// next `GET /ideas` can answer late, with the board as it was asked for; a
/// vote counted can lose its answer.
private final class FakeBoard: @unchecked Sendable {
    struct Row: Sendable {
        var id: String
        var status: String
        var votes: Int
        var day: Int
        var author: String?

        init(id: String, status: String, votes: Int, day: Int, author: String? = nil) {
            self.id = id
            self.status = status
            self.votes = votes
            self.day = day
            self.author = author
        }
    }

    private let lock = NSLock()
    private var _rows: [Row]
    private var voted: Set<String> = []
    private var created = 0
    private var nextIdeasAnswers: [MockResponse] = []
    private var nextIdeasAnswersOfStatus: [String: [MockResponse]] = [:]
    private var nextVoteAnswers: [MockResponse] = []
    private var lostVoteAnswers: [MockResponse] = []
    private var answersNextIdeasLate = false
    private var rowsReadEarlier: [Row]?
    private var _log: [String] = []

    init(_ rows: [Row]) {
        _rows = rows
    }

    /// The requests received, as "GET /ideas status=open page=1" or
    /// "POST /votes/batch a,b".
    var log: [String] { lock.withLock { _log } }

    var rows: [Row] { lock.withLock { _rows } }

    /// Changes the board on the server.
    func update(_ change: (inout [Row]) -> Void) {
        lock.withLock { change(&_rows) }
    }

    /// The next `GET /ideas` take these answers, in order.
    func failNextIdeas(_ answers: [MockResponse]) {
        lock.withLock { nextIdeasAnswers += answers }
    }

    /// The next `GET /ideas` of `status` take these answers, in order; the
    /// others answer as before.
    func failNextIdeas(of status: String, _ answers: [MockResponse]) {
        lock.withLock { nextIdeasAnswersOfStatus[status, default: []] += answers }
    }

    /// The next `POST /votes` take these answers, in order.
    func failNextVote(_ answers: [MockResponse]) {
        lock.withLock { nextVoteAnswers += answers }
    }

    /// The next `POST /votes` that counts a vote loses its answer: the vote
    /// is counted, and the request takes `answer` instead.
    func loseNextVoteAnswer(_ answer: MockResponse) {
        lock.withLock { lostVoteAnswers.append(answer) }
    }

    /// The next `GET /ideas` reads the board when it arrives and answers
    /// late: a 429 that asks to wait, then, asked again, the board as it was
    /// read, whatever changed meanwhile.
    func answerNextIdeasLate() {
        lock.withLock { answersNextIdeasLate = true }
    }

    /// The ids the server lists for `status` and `sort`, every page.
    func order(status: String?, sort: String?) -> [String] {
        lock.withLock { Self.ordered(_rows, status: status, sort: sort).map(\.id) }
    }

    func answer(_ request: URLRequest) -> MockResponse? {
        guard let url = request.url else { return nil }
        let path = url.path.replacingOccurrences(of: "/api/widget", with: "")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }) { _, last in last }
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        return lock.withLock {
            switch (request.httpMethod ?? "GET", path) {
            case ("GET", "/ideas") where query["ids"] != nil:
                // A read by id (0.4.0, "Notifications"): only the asked
                // ideas come back, as `GET /api/widget/ideas?ids=` answers.
                let ids = (query["ids"] ?? "").split(separator: ",").map(String.init)
                _log.append("GET /ideas ids=" + ids.joined(separator: ","))
                let listed = _rows.filter { ids.contains($0.id) }
                return .json(statusCode: 200, string: #"""
                { "ideas": [\#(listed.map(Self.json).joined(separator: ","))], "total": \#(listed.count), "hasMore": false }
                """#)
            case ("GET", "/ideas"):
                let asked = [query["status"].map { "status=\($0)" }, query["sort"].map { "sort=\($0)" }, "page=\(query["page"] ?? "1")"]
                _log.append((["GET /ideas"] + asked.compactMap { $0 }).joined(separator: " "))
                if !nextIdeasAnswers.isEmpty { return nextIdeasAnswers.removeFirst() }
                if let status = query["status"], let answer = nextIdeasAnswersOfStatus[status]?.first {
                    nextIdeasAnswersOfStatus[status]?.removeFirst()
                    return answer
                }
                if answersNextIdeasLate {
                    answersNextIdeasLate = false
                    rowsReadEarlier = _rows
                    return MockResponse(statusCode: 429, headers: ["Retry-After": "0.3"])
                }
                if let rows = rowsReadEarlier {
                    rowsReadEarlier = nil
                    return page(query, of: rows)
                }
                return page(query, of: _rows)
            case ("POST", "/votes/batch"):
                let ids = body["idea_ids"] as? [String] ?? []
                _log.append("POST /votes/batch " + ids.sorted().joined(separator: ","))
                let votes = ids.map { #""\#($0)": \#(voted.contains($0))"# }.joined(separator: ",")
                return .json(statusCode: 200, string: #"{ "votes": { \#(votes) } }"#)
            case ("POST", "/votes"):
                let id = body["idea_id"] as? String ?? ""
                _log.append("POST /votes \(id)")
                if !nextVoteAnswers.isEmpty { return nextVoteAnswers.removeFirst() }
                guard !voted.contains(id), let index = _rows.firstIndex(where: { $0.id == id }) else {
                    return .json(statusCode: 409, string: #"{ "error": "Already voted" }"#)
                }
                voted.insert(id)
                _rows[index].votes += 1
                if !lostVoteAnswers.isEmpty { return lostVoteAnswers.removeFirst() }
                return .json(statusCode: 201, string: "{}")
            case ("POST", "/ideas"):
                created += 1
                let row = Row(id: "new-\(created)", status: "open", votes: 0, day: 30)
                _rows.append(row)
                _log.append("POST /ideas")
                return .json(statusCode: 201, string: #"{ "idea": \#(Self.json(row)), "pending": false }"#)
            default:
                return nil
            }
        }
    }

    private func page(_ query: [String: String], of rows: [Row]) -> MockResponse {
        let all = Self.ordered(rows, status: query["status"], sort: query["sort"])
        let page = Int(query["page"] ?? "1") ?? 1
        let perPage = Int(query["per_page"] ?? "20") ?? 20
        let start = min((page - 1) * perPage, all.count)
        let rows = all[start..<min(start + perPage, all.count)]
        let hasMore = start + rows.count < all.count
        var counts = ["\"all\": \(_rows.count)"]
        for status in ["open", "under_consideration", "planned", "in_progress", "shipped", "closed"] {
            counts.append("\"\(status)\": \(_rows.filter { $0.status == status }.count)")
        }
        return .json(statusCode: 200, string: #"""
        { "ideas": [\#(rows.map(Self.json).joined(separator: ","))], "total": \#(all.count), "hasMore": \#(hasMore),
          "pagination": { "page": \#(page), "per_page": \#(perPage), "total": \#(all.count),
                          "total_pages": \#((all.count + perPage - 1) / perPage), "has_more": \#(hasMore) },
          "counts": { \#(counts.joined(separator: ", ")) } }
        """#)
    }

    private static func ordered(_ rows: [Row], status: String?, sort: String?) -> [Row] {
        rows.filter { status == nil || $0.status == status }.sorted { a, b in
            if sort == "recent" {
                if a.day != b.day { return a.day > b.day }
            } else if a.votes != b.votes {
                return a.votes > b.votes
            }
            return a.id > b.id
        }
    }

    private static func json(_ row: Row) -> String {
        let author = row.author.map { #""\#($0)""# } ?? "null"
        return #"""
        { "id": "\#(row.id)", "title": "Idea \#(row.id)", "description": null, "status": "\#(row.status)",
          "vote_count": \#(row.votes), "comment_count": 0,
          "created_at": "2026-10-\#(String(format: "%02d", row.day))T10:00:00.000Z", "topic": null, "author_ref": \#(author) }
        """#
    }
}
