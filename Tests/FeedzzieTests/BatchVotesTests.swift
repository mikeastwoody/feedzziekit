import XCTest
@testable import Feedzzie

/// Tests for the batch-votes feature: the `FeedzzieAPIClient.hasVotedBatch`
/// endpoint (`POST /api/widget/votes/batch`) and `FeedbackListVM`'s use of it to
/// seed voted state after a page loads. Reuses `MockURLProtocol`.

// MARK: - API client

final class HasVotedBatchAPITests: XCTestCase {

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

    private func makeClient(maxRetries: Int = 0) -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_testkey",
            configuration: state.makeConfiguration(),
            maxRetries: maxRetries
        )
    }

    // (a) decodes the { votes: { … } } map
    func testHasVotedBatchDecodesVotesMap() async throws {
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-1": true, "idea-2": false } }"#))
        let client = makeClient()

        let result = try await client.hasVotedBatch(ideaIds: ["idea-1", "idea-2"], anonymousId: "anon-1")

        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result["idea-1"], true)
        XCTAssertEqual(result["idea-2"], false)
    }

    // (a) sends the correct path + snake_case body
    func testHasVotedBatchHitsCorrectPathAndSnakeCaseBody() async throws {
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-1": true } }"#))
        let client = makeClient()

        _ = try await client.hasVotedBatch(ideaIds: ["idea-1", "idea-2"], anonymousId: "anon-xyz")

        let req = try XCTUnwrap(state.capturedRequests.first)
        XCTAssertEqual(req.url?.path, "/api/widget/votes/batch")
        XCTAssertEqual(req.httpMethod, "POST")

        let bodyData = try XCTUnwrap(req.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        XCTAssertEqual(body["idea_ids"] as? [String], ["idea-1", "idea-2"])
        XCTAssertEqual(body["anonymous_id"] as? String, "anon-xyz")
        // camelCase variants must be absent
        XCTAssertNil(body["ideaIds"], "must send snake_case idea_ids")
        XCTAssertNil(body["anonymousId"], "must send snake_case anonymous_id")
    }

    // Empty input → no request, empty map
    func testHasVotedBatchEmptyReturnsEmptyWithoutRequest() async throws {
        let client = makeClient()
        let result = try await client.hasVotedBatch(ideaIds: [], anonymousId: "anon-1")

        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(state.requestCount, 0, "empty id list must not hit the network")
    }
}

// MARK: - FeedbackListVM seeding

@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
final class BatchVotesVMTests: XCTestCase {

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

    // MARK: Helpers

    @MainActor
    private func makeVM(maxRetries: Int = 0) -> FeedbackListVM {
        let client = FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: maxRetries
        )
        return FeedbackListVM(client: client, anonymousID: "anon-1")
    }

    private func idea(_ id: String, votes: Int) -> String {
        """
        { "id": "\(id)", "title": "Idea \(id)", "description": null, "status": "open",
          "vote_count": \(votes), "comment_count": 0,
          "created_at": "2026-06-17T10:00:00.000Z", "topic": null }
        """
    }

    private func ideasPage(_ ideas: [String]) -> String {
        """
        {
          "ideas": [ \(ideas.joined(separator: ",\n")) ],
          "total": \(ideas.count), "hasMore": false,
          "pagination": { "page": 1, "per_page": 20, "total": \(ideas.count), "total_pages": 1, "has_more": false }
        }
        """
    }

    private let voteJSON = #"{ "vote": { "id": "v1", "idea_id": "idea-a", "anonymous_id": "anon-1" } }"#

    // (b) loadInitial seeds votedByIdeaID from the batch response
    @MainActor
    func testLoadInitialSeedsVotedStateFromBatch() async {
        let vm = makeVM()
        // Order matters: the ideas page is consumed first, then the batch response.
        state.enqueue(.json(statusCode: 200, string: ideasPage([
            idea("idea-a", votes: 3),
            idea("idea-b", votes: 1),
        ])))
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-a": true, "idea-b": false } }"#))

        await vm.loadInitial()

        XCTAssertEqual(vm.ideas.map(\.id), ["idea-a", "idea-b"])
        XCTAssertTrue(vm.hasVoted(vm.ideas[0]), "idea-a seeded as voted from the batch")
        XCTAssertFalse(vm.hasVoted(vm.ideas[1]), "idea-b seeded as not voted")
        XCTAssertNil(vm.errorMessage)
    }

    // (c) a batch error is swallowed and does not break the list
    @MainActor
    func testBatchSeedErrorIsSwallowed() async {
        let vm = makeVM(maxRetries: 0)
        state.enqueue(.json(statusCode: 200, string: ideasPage([
            idea("idea-a", votes: 3),
            idea("idea-b", votes: 1),
        ])))
        // 401 is non-retryable → the seed fails fast; the failure must be swallowed.
        state.enqueue(.json(statusCode: 401, string: #"{ "error": "bad key" }"#))

        await vm.loadInitial()

        XCTAssertEqual(vm.ideas.count, 2, "the list still loads even if the seed fails")
        XCTAssertNil(vm.errorMessage, "a failed seed must not surface an error")
        XCTAssertFalse(vm.hasVoted(vm.ideas[0]), "unknown flag defaults to not-voted")
        XCTAssertFalse(vm.hasVoted(vm.ideas[1]))
    }

    // (d) a batch result must NOT clobber an idea flipped optimistically while
    // the batch was in flight.
    @MainActor
    func testBatchSeedDoesNotClobberOptimisticFlip() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: ideasPage([idea("idea-a", votes: 5)])))
        // The seed says idea-a is NOT voted — a stale value that must not win.
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-a": false } }"#))
        // The optimistic vote's POST (request #3) succeeds.
        state.enqueue(.json(statusCode: 201, string: voteJSON))

        // Run the load concurrently. loadInitial fetches the ideas page (request
        // #1), then fires the batch (request #2). Once both are captured, the
        // batch response is locked in, so the flip below becomes request #3.
        async let load: Void = vm.loadInitial()
        while state.requestCount < 2 { await Task.yield() }

        // Flip idea-a to voted while the batch is in flight.
        await vm.toggleVote(vm.ideas[0])
        await load

        XCTAssertTrue(vm.hasVoted(vm.ideas[0]), "the optimistic vote must survive the stale seed")
        XCTAssertEqual(vm.ideas.first?.voteCount, 6, "optimistic +1 is kept")
        XCTAssertNil(vm.errorMessage)
    }
}
