import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.2.2, the regression of 0.2.1: on coming back to the board the
/// connection was lost (`NSURLErrorNetworkConnectionLost`, -1005) and the board
/// showed "Something went wrong — Network error: The network connection was
/// lost." in an alert over an empty board, though loading again showed the
/// ideas. A read is now sent once more after a connection failure that passes,
/// and a load that still fails never empties the board or raises the alert.
///
/// Every test here uses only what 0.2.1 already had, so it runs against it too,
/// and fails there.
final class NetworkRecoveryTests: XCTestCase {

    private var state: MockURLProtocolState!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
    }

    override func tearDown() {
        state.unregister()
        state = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// The default budget: a call may be sent again once.
    private func makeClient() -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: 1
        )
    }

    @MainActor
    private func makeVM() -> FeedbackListVM {
        FeedbackListVM(client: makeClient(), anonymousID: "anon-1")
    }

    /// One page of `GET /ideas` with these ids.
    private func page(_ ids: [String]) -> MockResponse {
        let list = ids.map {
            #"""
            { "id": "\#($0)", "title": "Idea \#($0)", "description": null, "status": "open",
              "vote_count": 1, "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z", "topic": null }
            """#
        }.joined(separator: ",")
        return .json(statusCode: 200, string: #"""
        { "ideas": [\#(list)], "total": \#(ids.count), "hasMore": false,
          "pagination": { "page": 1, "per_page": 20, "total": \#(ids.count), "total_pages": 1, "has_more": false } }
        """#)
    }

    private let noVotes = MockResponse.json(statusCode: 200, string: #"{ "votes": {} }"#)

    private var ideasRequests: [URLRequest] {
        state.capturedRequests.filter { $0.url?.path == "/api/widget/ideas" && $0.httpMethod == "GET" }
    }

    // MARK: - The board

    /// A board opened on a flaky connection: its first request loses the
    /// connection. The board asks once more by itself and shows its ideas,
    /// with no alert. In 0.2.1 it showed the alert over an empty board.
    @MainActor
    func testABoardWhoseConnectionDropsOnceShowsItsIdeasWithNoAlert() async {
        let vm = makeVM()
        state.enqueue(.failure(.networkConnectionLost))
        state.enqueue(page(["a", "b"]))
        state.enqueue(noVotes)

        await vm.loadInitial()

        XCTAssertEqual(vm.ideas.map(\.id), ["a", "b"])
        XCTAssertNil(vm.errorMessage, "no alert")
        XCTAssertEqual(ideasRequests.count, 2, "asked once more")
    }

    /// A reload of a board with ideas on screen that keeps failing leaves them
    /// there, with no alert. In 0.2.1 it emptied the board under the alert.
    @MainActor
    func testAReloadThatKeepsFailingKeepsTheIdeasWithNoAlert() async {
        let vm = makeVM()
        state.enqueue(page(["a", "b"]))
        state.enqueue(noVotes)
        await vm.loadInitial()
        XCTAssertEqual(vm.ideas.map(\.id), ["a", "b"])

        state.enqueue(.failure(.networkConnectionLost))
        state.enqueue(.failure(.networkConnectionLost))
        await vm.loadInitial()

        XCTAssertEqual(vm.ideas.map(\.id), ["a", "b"], "the ideas on screen stay")
        XCTAssertNil(vm.errorMessage, "no alert")
        XCTAssertEqual(ideasRequests.count, 3, "the reload asked twice")
    }

    // MARK: - The client

    /// A read that loses its connection once is sent once more and answers.
    func testAReadThatLosesItsConnectionOnceIsSentAgain() async throws {
        let client = makeClient()
        state.enqueue(.failure(.networkConnectionLost))
        state.enqueue(page(["a"]))

        let response = try await client.ideas()

        XCTAssertEqual(response.ideas.map(\.id), ["a"])
        XCTAssertEqual(state.requestCount, 2)
    }

    /// The batch lookups of votes are reads too, though sent as POST.
    func testTheBatchLookupOfVotesIsSentAgain() async throws {
        let client = makeClient()
        state.enqueue(.failure(.networkConnectionLost))
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "a": true } }"#))

        let votes = try await client.hasVotedBatch(ideaIds: ["a"], anonymousId: "anon-1")

        XCTAssertEqual(votes, ["a": true])
        XCTAssertEqual(state.requestCount, 2)
    }
}
