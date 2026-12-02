import SwiftUI
import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.2.0: the idea's detail votes through the board that opened it
/// (or a board of the idea alone). A vote that fails says so on the detail, and
/// a vote that subscribes (``FeedzzieConfig/autoSubscribeOnVote``) turns the
/// detail's bell on.
/// Thread-safe collector for `Feedzzie.onClosedLoopEvent` callbacks (the closure is `@Sendable`).
private final class EventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [Feedzzie.ClosedLoopEvent] = []
    func append(_ e: Feedzzie.ClosedLoopEvent) { lock.withLock { _events.append(e) } }
    var events: [Feedzzie.ClosedLoopEvent] { lock.withLock { _events } }
}

@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
final class DetailVoteTests: XCTestCase {

    private var state: MockURLProtocolState!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
        MainActor.assumeIsolated { Feedzzie.config.closedLoop = .show }
    }

    override func tearDown() {
        state.unregister()
        state = nil
        MainActor.assumeIsolated {
            Feedzzie.config = FeedzzieConfig()
            Feedzzie.onClosedLoopEvent = nil
            Feedzzie.reset()
        }
        super.tearDown()
    }

    private let subscribePath = "/api/widget/ideas/idea-1/subscribe"
    private let voteJSON = #"{ "vote": { "id": "v1", "idea_id": "idea-1", "anonymous_id": "anon-1" } }"#

    private let idea = Idea(id: "idea-1", title: "Dark mode", status: .open, voteCount: 5, commentCount: 0, createdAt: .now)

    private func makeClient() -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: 0
        )
    }

    private func makeStore() -> SubscriptionStore {
        SubscriptionStore(defaults: UserDefaults(suiteName: temporarySuiteName())!)
    }

    /// A board of the idea alone, as a detail opened on its own uses, where
    /// the user has not voted.
    @MainActor
    private func makeBoard() async -> FeedbackListVM {
        let board = FeedbackListVM(client: makeClient(), anonymousID: "anon-1")
        board.showOnly(idea)
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-1": false } }"#))
        await board.seedVotes()
        return board
    }

    // MARK: - The bell

    /// A vote from the detail that subscribes turns the bell on, and records
    /// the follow for the updates badge, as the bell itself would.
    @MainActor
    func testAVoteThatSubscribesTurnsTheDetailsBellOn() async {
        Feedzzie.config.autoSubscribeOnVote = true
        let board = await makeBoard()
        let store = makeStore()
        let detail = IdeaDetailVM(idea: idea, client: makeClient(), anonymousID: "anon-1", store: store)
        XCTAssertFalse(detail.subscribed)

        state.enqueue(.json(statusCode: 201, string: voteJSON))
        state.enqueue(.json(statusCode: 200, string: #"{ "subscribed": true }"#))
        await detail.toggleVote(on: board)

        XCTAssertTrue(board.hasVoted(idea))
        XCTAssertNotNil(state.capturedRequests.first { $0.url?.path == subscribePath })
        XCTAssertTrue(detail.subscribed, "the bell shows the subscribe the vote made")
        XCTAssertTrue(store.subscribedIDs().contains("idea-1"))
    }

    /// A vote that subscribes nothing leaves the bell as it was.
    @MainActor
    func testAVoteThatSubscribesNothingLeavesTheBell() async {
        Feedzzie.config.autoSubscribeOnVote = false
        let board = await makeBoard()
        let store = makeStore()
        let detail = IdeaDetailVM(idea: idea, client: makeClient(), anonymousID: "anon-1", store: store)

        state.enqueue(.json(statusCode: 201, string: voteJSON))
        await detail.toggleVote(on: board)

        XCTAssertTrue(board.hasVoted(idea))
        XCTAssertFalse(detail.subscribed)
        XCTAssertFalse(store.subscribedIDs().contains("idea-1"))
    }

    /// The bell's subscribe is the board's too: a vote after it does not
    /// subscribe again, nor announce a second follow.
    @MainActor
    func testAVoteAfterTheBellSubscribedDoesNotSubscribeAgain() async {
        Feedzzie.config.autoSubscribeOnVote = true
        let box = EventBox()
        Feedzzie.onClosedLoopEvent = { box.append($0) }
        let board = await makeBoard()
        let detail = IdeaDetailVM(idea: idea, client: makeClient(), anonymousID: "anon-1", store: makeStore())

        state.enqueue(.json(statusCode: 200, string: #"{ "subscribed": true }"#))
        await detail.toggleSubscribe(on: board)
        XCTAssertTrue(board.isSubscribed(idea))

        state.enqueue(.json(statusCode: 201, string: voteJSON))
        await detail.toggleVote(on: board)

        XCTAssertTrue(board.hasVoted(idea))
        XCTAssertEqual(state.capturedRequests.filter { $0.url?.path == subscribePath }.count, 1)
        XCTAssertEqual(box.events.filter { $0 == .subscribed(ideaID: "idea-1") }.count, 1)
        XCTAssertTrue(detail.subscribed)
    }

    // MARK: - A vote that fails

    /// A vote from the detail that fails rolls back and leaves its message on
    /// the board the detail shows it from.
    @MainActor
    func testAFailedVoteFromTheDetailLeavesItsMessageOnTheBoard() async {
        Feedzzie.config.autoSubscribeOnVote = true
        let board = await makeBoard()
        let detail = IdeaDetailVM(idea: idea, client: makeClient(), anonymousID: "anon-1", store: makeStore())

        state.enqueue(.json(statusCode: 403, string: #"{ "error": "forbidden" }"#))
        await detail.toggleVote(on: board)

        XCTAssertFalse(board.hasVoted(idea), "the vote rolls back")
        XCTAssertEqual(board.ideas.first?.voteCount, 5)
        XCTAssertNotNil(board.errorMessage)
        XCTAssertFalse(detail.subscribed)
        XCTAssertNil(state.capturedRequests.first { $0.url?.path == subscribePath })
    }

    // MARK: - An idea the board no longer lists

    /// A board whose reload took the detail's row away: it lists another idea.
    @MainActor
    private func makeBoardWithoutTheIdea() -> FeedbackListVM {
        let board = FeedbackListVM(client: makeClient(), anonymousID: "anon-1")
        board.showOnly(Idea(id: "idea-2", title: "Widgets", status: .open, voteCount: 1, commentCount: 0, createdAt: .now))
        return board
    }

    /// The detail's vote still votes on an idea the board no longer lists,
    /// and the detail reads its count and state from the board; no row is
    /// added.
    @MainActor
    func testAVoteOnAnIdeaTheBoardNoLongerListsStillVotes() async {
        let board = makeBoardWithoutTheIdea()
        let detail = IdeaDetailVM(idea: idea, client: makeClient(), anonymousID: "anon-1", store: makeStore())

        state.enqueue(.json(statusCode: 201, string: voteJSON))
        await detail.toggleVote(on: board)

        XCTAssertNotNil(state.capturedRequests.first { $0.url?.path == "/api/widget/votes" && $0.httpMethod == "POST" })
        XCTAssertTrue(board.hasVoted(idea))
        XCTAssertEqual(board.voteCount(of: idea), 6)
        XCTAssertNil(board.errorMessage)
        XCTAssertEqual(board.ideas.map(\.id), ["idea-2"], "no row is added")
    }

    /// The same vote that fails rolls its count and its state back, and says so.
    @MainActor
    func testAFailedVoteOnAnIdeaTheBoardNoLongerListsRollsBack() async {
        let board = makeBoardWithoutTheIdea()
        let detail = IdeaDetailVM(idea: idea, client: makeClient(), anonymousID: "anon-1", store: makeStore())

        state.enqueue(.json(statusCode: 403, string: #"{ "error": "forbidden" }"#))
        await detail.toggleVote(on: board)

        XCTAssertFalse(board.hasVoted(idea))
        XCTAssertEqual(board.voteCount(of: idea), 5)
        XCTAssertNotNil(board.errorMessage)
    }

    /// The detail shows the failures of the board it votes through: the board
    /// that pushed it, or its own board of the idea alone.
    @MainActor
    func testTheDetailShowsTheFailuresOfTheBoardItVotesThrough() {
        let board = FeedbackListVM(client: makeClient(), anonymousID: "anon-1")
        let pushed = reflectedValues(of: FZBoardErrorAlert.self, in: Feedzzie.IdeaDetailView(idea: idea, board: board).body)
        XCTAssertEqual(pushed.count, 1)
        XCTAssertTrue(pushed.first?.board === board)

        let onItsOwn = reflectedValues(of: FZBoardErrorAlert.self, in: Feedzzie.IdeaDetailView(idea: idea).body)
        XCTAssertEqual(onItsOwn.count, 1)
    }
}
