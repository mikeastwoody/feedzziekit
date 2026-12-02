import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.3.0: a pull to refresh within ten seconds of its screen's
/// last successful load sends no request and leaves the screen as it is. A
/// pull past them reloads, a failed load does not count, and the board and the
/// roadmap each have their own time. The clock is the test's own: nothing
/// sleeps. Also what one pull sends on each screen, which sets the ten seconds
/// (``FZRefreshCooldown/interval``).
///
/// Every test but the count pulls once within the ten seconds and expects
/// nothing to be sent, so each fails when every pull reloads, as before 0.3.0.
final class RefreshCooldownTests: XCTestCase {

    private var state: MockURLProtocolState!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
    }

    override func tearDown() {
        state.unregister()
        state = nil
        MainActor.assumeIsolated { Feedzzie.config = FeedzzieConfig() }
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

    /// A client with the default budget (a call sent again once) that does
    /// not wait before sending one again.
    private func makeClient() -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            bundleId: nil,
            session: URLSession(configuration: state.makeConfiguration()),
            pause: { _ in }
        )
    }

    @MainActor
    private func makeBoard(_ clock: TestClock, pendingIdeas: PendingIdeaStore? = nil) -> FeedbackListVM {
        FeedbackListVM(client: makeClient(), anonymousID: "anon-1", pendingIdeas: pendingIdeas, now: { clock.now })
    }

    @MainActor
    private func makeRoadmap(_ clock: TestClock) -> RoadmapVM {
        RoadmapVM(client: makeClient(), anonymousID: "anon-1", now: { clock.now })
    }

    /// One page of `GET /ideas` with these open ideas, `counts` and `hasMore`.
    private func page(_ ids: [String], all: Int? = nil, hasMore: Bool = false) -> MockResponse {
        let list = ids.map {
            #"""
            { "id": "\#($0)", "title": "Idea \#($0)", "description": null, "status": "open",
              "vote_count": 1, "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z", "topic": null }
            """#
        }.joined(separator: ",")
        let counts = all.map { #", "counts": { "all": \#($0), "open": \#($0) }"# } ?? ""
        return .json(statusCode: 200, string: #"""
        { "ideas": [\#(list)], "total": \#(ids.count), "hasMore": \#(hasMore),
          "pagination": { "page": 1, "per_page": 20, "total": \#(ids.count), "total_pages": 1, "has_more": \#(hasMore) }\#(counts) }
        """#)
    }

    private let noVotes = MockResponse.json(statusCode: 200, string: #"{ "votes": {} }"#)

    /// The connection lost on a request and on the one sent after it.
    private func enqueueConnectionLostTwice() {
        state.enqueue(.failure(.networkConnectionLost))
        state.enqueue(.failure(.networkConnectionLost))
    }

    /// The requests sent after the first `count`, as "GET /ideas".
    private func requests(after count: Int) -> [String] {
        state.capturedRequests.dropFirst(count).map { request in
            let path = request.url?.path ?? ""
            return "\(request.httpMethod ?? "GET") \(path.replacingOccurrences(of: "/api/widget", with: ""))"
        }
    }

    @MainActor
    private func openIdeas(_ roadmap: RoadmapVM) -> [String] {
        roadmap.columns.first { $0.status == .open }?.ideas.map(\.id) ?? []
    }

    // MARK: - Within the ten seconds

    /// A second pull 9.999 s after the first sends no request and leaves the
    /// board as that pull left it, with no load running and no failure.
    @MainActor
    func testASecondPullWithinTheThresholdSendsNothingAndKeepsTheBoard() async {
        let clock = TestClock()
        let board = makeBoard(clock)
        state.enqueue(page(["a"], all: 1))
        state.enqueue(noVotes)
        await board.loadInitial()
        clock.advance(FZRefreshCooldown.interval)
        state.enqueue(page(["b", "a"], all: 2))
        state.enqueue(noVotes)
        await board.refresh()
        XCTAssertEqual(board.ideas.map(\.id), ["b", "a"], "the first pull reloads")

        clock.advance(.milliseconds(9_999))
        let sent = state.requestCount
        state.enqueue(page(["c"], all: 1))
        await board.refresh()

        XCTAssertEqual(requests(after: sent), [], "the second pull sends nothing")
        XCTAssertEqual(board.ideas.map(\.id), ["b", "a"])
        XCTAssertEqual(board.counts?.all, 2)
        XCTAssertFalse(board.isLoadingInitial)
        XCTAssertNil(board.loadErrorMessage)
        XCTAssertNil(board.errorMessage)
    }

    // MARK: - Past them

    /// A pull ten seconds after the board's last successful load reloads it
    /// with one request, as its ideas are the ones it has, and 9.999 s is not
    /// enough; the ten seconds then count from that reload.
    @MainActor
    func testAPullPastTheThresholdSendsOneRequest() async {
        let clock = TestClock()
        let board = makeBoard(clock)
        state.enqueue(page(["a"], all: 1))
        state.enqueue(noVotes)
        await board.loadInitial()

        clock.advance(.milliseconds(9_999))
        var sent = state.requestCount
        await board.refresh()
        XCTAssertEqual(requests(after: sent), [], "9.999 s after the load")

        clock.advance(.milliseconds(1))
        sent = state.requestCount
        state.enqueue(page(["a"], all: 3))
        await board.refresh()
        XCTAssertEqual(requests(after: sent), ["GET /ideas"], "10 s after the load")
        XCTAssertEqual(board.counts?.all, 3, "the reload's counts")

        clock.advance(.seconds(9))
        sent = state.requestCount
        await board.refresh()
        XCTAssertEqual(requests(after: sent), [], "9 s after the reload")
    }

    // MARK: - A failed load

    /// A load that fails does not count: 3 s after a load that succeeded and
    /// 1 s after the SDK's own reload failed (as on coming back from an
    /// idea), the pull is sent and clears the failure; the ten seconds then
    /// count from it.
    @MainActor
    func testAPullAfterAFailedLoadIsSent() async {
        let clock = TestClock()
        let board = makeBoard(clock)
        state.enqueue(page(["a"], all: 1))
        state.enqueue(noVotes)
        await board.loadInitial()

        clock.advance(.seconds(2))
        enqueueConnectionLostTwice()
        await board.loadInitial()
        XCTAssertNotNil(board.loadErrorMessage)
        XCTAssertEqual(board.ideas.map(\.id), ["a"], "a failed load keeps the ideas")

        clock.advance(.seconds(1))
        var sent = state.requestCount
        state.enqueue(page(["a"], all: 1))
        await board.refresh()
        XCTAssertEqual(requests(after: sent), ["GET /ideas"], "the pull after the failure")
        XCTAssertNil(board.loadErrorMessage)

        clock.advance(.seconds(1))
        sent = state.requestCount
        await board.refresh()
        XCTAssertEqual(requests(after: sent), [], "1 s after the pull loaded")
    }

    /// A next page that fails is a failed load too: the pull after it is
    /// sent, and the one after that pull is not.
    @MainActor
    func testAPullAfterAFailedNextPageIsSent() async {
        let clock = TestClock()
        let board = makeBoard(clock)
        state.enqueue(page(["a"], hasMore: true))
        state.enqueue(noVotes)
        await board.loadInitial()

        clock.advance(.seconds(1))
        enqueueConnectionLostTwice()
        await board.loadMore()
        XCTAssertNotNil(board.loadErrorMessage)

        clock.advance(.seconds(1))
        var sent = state.requestCount
        state.enqueue(page(["a"]))
        await board.refresh()
        XCTAssertEqual(requests(after: sent), ["GET /ideas"], "the pull after the failed page")
        XCTAssertNil(board.loadErrorMessage)

        clock.advance(.seconds(1))
        sent = state.requestCount
        await board.refresh()
        XCTAssertEqual(requests(after: sent), [], "1 s after the pull loaded")
    }

    /// The roadmap's reload that fails still shows its alert, and the pull
    /// after it is sent; the one after that is not.
    @MainActor
    func testTheRoadmapsFailedReloadShowsItsAlertAndThePullAfterItIsSent() async {
        let clock = TestClock()
        let roadmap = makeRoadmap(clock)
        state.enqueue(page(["a"]))
        await roadmap.load()

        clock.advance(FZRefreshCooldown.interval)
        var sent = state.requestCount
        let serverError = MockResponse.json(statusCode: 500, string: #"{ "error": "Internal" }"#)
        state.enqueueAll([serverError, serverError])
        await roadmap.refresh()
        XCTAssertEqual(requests(after: sent), ["GET /ideas", "GET /ideas"], "a read is sent once more after a 5xx")
        XCTAssertNotNil(roadmap.errorMessage, "the alert")

        clock.advance(.seconds(1))
        sent = state.requestCount
        state.enqueue(page(["a"]))
        await roadmap.refresh()
        XCTAssertEqual(requests(after: sent), ["GET /ideas"], "the pull after the failure")
        XCTAssertNil(roadmap.errorMessage)
        XCTAssertEqual(openIdeas(roadmap), ["a"])

        clock.advance(.seconds(1))
        sent = state.requestCount
        await roadmap.refresh()
        XCTAssertEqual(requests(after: sent), [], "1 s after the pull loaded")
    }

    // MARK: - Each screen its own time

    /// 11 s after the board loaded and 3 s after the roadmap did, the board's
    /// pull reloads it and the roadmap's sends nothing and keeps its columns.
    @MainActor
    func testTheBoardAndTheRoadmapEachHaveTheirOwnTime() async {
        let clock = TestClock()
        let board = makeBoard(clock)
        let roadmap = makeRoadmap(clock)
        state.enqueue(page(["a"], all: 1))
        state.enqueue(noVotes)
        await board.loadInitial()
        clock.advance(.seconds(8))
        state.enqueue(page(["a", "b"]))
        await roadmap.load()

        clock.advance(.seconds(3))
        var sent = state.requestCount
        state.enqueue(page(["a"], all: 1))
        await board.refresh()
        XCTAssertEqual(requests(after: sent), ["GET /ideas"], "the board, 11 s after its load")

        sent = state.requestCount
        state.enqueue(page(["c"]))
        await roadmap.refresh()
        XCTAssertEqual(requests(after: sent), [], "the roadmap, 3 s after its load")
        XCTAssertEqual(openIdeas(roadmap), ["a", "b"])
        XCTAssertNil(roadmap.errorMessage)
    }

    // MARK: - What one pull sends

    /// The count behind the ten seconds. A pull on the board sends 1 read,
    /// `GET /ideas`, when its ideas are the ones it has; 1 more,
    /// `POST /votes/batch`, when a new idea comes; and 1 more,
    /// `GET /ideas/status`, while this device has an idea in review. A pull
    /// on the roadmap sends 1. The board's first load sends 2.
    @MainActor
    func testWhatOnePullSendsOnEachScreen() async {
        let clock = TestClock()
        let pending = PendingIdeaStore(defaults: nil)
        let board = makeBoard(clock, pendingIdeas: pending)
        state.enqueue(page(["a"]))
        state.enqueue(noVotes)
        await board.loadInitial()
        XCTAssertEqual(requests(after: 0), ["GET /ideas", "POST /votes/batch"], "the board's first load")

        clock.advance(FZRefreshCooldown.interval)
        var sent = state.requestCount
        state.enqueue(page(["a"]))
        await board.refresh()
        XCTAssertEqual(requests(after: sent), ["GET /ideas"], "the same ideas")

        clock.advance(FZRefreshCooldown.interval)
        sent = state.requestCount
        state.enqueueAll([page(["b", "a"]), noVotes])
        await board.refresh()
        XCTAssertEqual(requests(after: sent), ["GET /ideas", "POST /votes/batch"], "a new idea")

        pending.add(Idea(id: "p", title: "Mine", status: .open, voteCount: 0, commentCount: 0, createdAt: Date()))
        clock.advance(FZRefreshCooldown.interval)
        sent = state.requestCount
        state.enqueueAll([
            page(["c", "b", "a"]),
            noVotes,
            .json(statusCode: 200, string: #"{ "ideas": [{ "id": "p", "status": "pending" }] }"#),
        ])
        await board.refresh()
        XCTAssertEqual(
            requests(after: sent),
            ["GET /ideas", "POST /votes/batch", "GET /ideas/status"],
            "a new idea, and one of this device in review"
        )

        let roadmap = makeRoadmap(clock)
        state.enqueue(page(["a"]))
        await roadmap.load()
        clock.advance(FZRefreshCooldown.interval)
        sent = state.requestCount
        state.enqueue(page(["a"]))
        await roadmap.refresh()
        XCTAssertEqual(requests(after: sent), ["GET /ideas"], "the roadmap")
    }
}
