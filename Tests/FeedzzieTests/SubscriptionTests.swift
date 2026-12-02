import XCTest
@testable import Feedzzie

/// Tests for the subscription ("notify me when it ships") closed loop:
/// - `FeedzzieAPIClient.subscribe` / `unsubscribe` / `subscribedBatch`,
/// - `IdeaDetailVM.toggleSubscribe()` (optimistic flip / rollback / events),
/// - `FeedbackListVM`'s `autoSubscribeOnVote` behaviour.
/// Reuses `MockURLProtocol`.

/// Thread-safe collector for `Feedzzie.onClosedLoopEvent` callbacks (the closure is `@Sendable`).
private final class EventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [Feedzzie.ClosedLoopEvent] = []
    func append(_ e: Feedzzie.ClosedLoopEvent) { lock.withLock { _events.append(e) } }
    var events: [Feedzzie.ClosedLoopEvent] { lock.withLock { _events } }
}

// MARK: - API client

final class SubscribeAPITests: XCTestCase {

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

    // subscribe → POST /api/widget/ideas/{id}/subscribe, snake_case body, decode { subscribed }.
    func testSubscribeHitsPathMethodBodyAndDecodes() async throws {
        state.enqueue(.json(statusCode: 200, string: #"{ "subscribed": true }"#))
        let client = makeClient()

        let result = try await client.subscribe(ideaId: "idea-1", anonymousId: "anon-xyz")

        XCTAssertTrue(result, "subscribe decodes { subscribed: true }")
        let req = try XCTUnwrap(state.capturedRequests.first)
        XCTAssertEqual(req.url?.path, "/api/widget/ideas/idea-1/subscribe")
        XCTAssertEqual(req.httpMethod, "POST")
        let bodyData = try XCTUnwrap(req.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        XCTAssertEqual(body["anonymous_id"] as? String, "anon-xyz")
        XCTAssertNil(body["anonymousId"], "must send snake_case anonymous_id")
    }

    // unsubscribe → DELETE the same path, decode { subscribed: false }.
    func testUnsubscribeHitsPathMethodBodyAndDecodes() async throws {
        state.enqueue(.json(statusCode: 200, string: #"{ "subscribed": false }"#))
        let client = makeClient()

        let result = try await client.unsubscribe(ideaId: "idea-1", anonymousId: "anon-xyz")

        XCTAssertFalse(result, "unsubscribe decodes { subscribed: false }")
        let req = try XCTUnwrap(state.capturedRequests.first)
        XCTAssertEqual(req.url?.path, "/api/widget/ideas/idea-1/subscribe")
        XCTAssertEqual(req.httpMethod, "DELETE")
        let bodyData = try XCTUnwrap(req.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        XCTAssertEqual(body["anonymous_id"] as? String, "anon-xyz")
    }

    // subscribedBatch decodes the { subscriptions: { … } } map + sends snake_case body.
    func testSubscribedBatchDecodesMapAndSnakeCaseBody() async throws {
        state.enqueue(.json(statusCode: 200, string: #"{ "subscriptions": { "idea-1": true, "idea-2": false } }"#))
        let client = makeClient()

        let result = try await client.subscribedBatch(ideaIds: ["idea-1", "idea-2"], anonymousId: "anon-1")

        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result["idea-1"], true)
        XCTAssertEqual(result["idea-2"], false)

        let req = try XCTUnwrap(state.capturedRequests.first)
        XCTAssertEqual(req.url?.path, "/api/widget/subscriptions/batch")
        XCTAssertEqual(req.httpMethod, "POST")
        let bodyData = try XCTUnwrap(req.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        XCTAssertEqual(body["idea_ids"] as? [String], ["idea-1", "idea-2"])
        XCTAssertEqual(body["anonymous_id"] as? String, "anon-1")
        XCTAssertNil(body["ideaIds"], "must send snake_case idea_ids")
    }

    // Empty input → no request, empty map.
    func testSubscribedBatchEmptyReturnsEmptyWithoutRequest() async throws {
        let client = makeClient()
        let result = try await client.subscribedBatch(ideaIds: [], anonymousId: "anon-1")
        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(state.requestCount, 0, "empty id list must not hit the network")
    }
}

// MARK: - IdeaDetailVM.toggleSubscribe

@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
final class SubscribeDetailVMTests: XCTestCase {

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
            Feedzzie.onClosedLoopEvent = nil
            Feedzzie.reset()
        }
        super.tearDown()
    }

    @MainActor
    private func makeVM(idea: Idea, anonymousID: String = "anon-1", maxRetries: Int = 0) -> IdeaDetailVM {
        let client = FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: maxRetries
        )
        return IdeaDetailVM(idea: idea, client: client, anonymousID: anonymousID)
    }

    private func makeIdea(subscribed: Bool? = nil) -> Idea {
        Idea(
            id: "idea-1",
            title: "Dark mode",
            status: .open,
            voteCount: 5,
            commentCount: 0,
            createdAt: .now,
            subscribed: subscribed
        )
    }

    // subscribed seeds from Idea.subscribed.
    @MainActor
    func testSubscribedSeedsFromIdea() {
        XCTAssertTrue(makeVM(idea: makeIdea(subscribed: true)).subscribed)
        XCTAssertFalse(makeVM(idea: makeIdea(subscribed: false)).subscribed)
        XCTAssertFalse(makeVM(idea: makeIdea(subscribed: nil)).subscribed, "nil defaults to not-subscribed")
    }

    // Optimistic flip persists on success + emits .subscribed.
    @MainActor
    func testToggleSubscribePersistsAndEmitsSubscribed() async {
        let box = EventBox()
        Feedzzie.onClosedLoopEvent = { box.append($0) }
        let vm = makeVM(idea: makeIdea(subscribed: false))
        XCTAssertFalse(vm.subscribed)

        state.enqueue(.json(statusCode: 200, string: #"{ "subscribed": true }"#))
        await vm.toggleSubscribe()

        XCTAssertTrue(vm.subscribed, "a successful subscribe persists the flip")
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(state.capturedRequests.last?.url?.path, "/api/widget/ideas/idea-1/subscribe")
        XCTAssertEqual(state.capturedRequests.last?.httpMethod, "POST")
        XCTAssertTrue(box.events.contains(.subscribed(ideaID: "idea-1")),
                      "expected a .subscribed event — got \(box.events)")
    }

    // Toggling from subscribed unsubscribes (DELETE) + emits .unsubscribed.
    @MainActor
    func testToggleSubscribeFromSubscribedUnsubscribesAndEmits() async {
        let box = EventBox()
        Feedzzie.onClosedLoopEvent = { box.append($0) }
        let vm = makeVM(idea: makeIdea(subscribed: true))
        XCTAssertTrue(vm.subscribed)

        state.enqueue(.json(statusCode: 200, string: #"{ "subscribed": false }"#))
        await vm.toggleSubscribe()

        XCTAssertFalse(vm.subscribed, "toggling off persists as not-subscribed")
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(state.capturedRequests.last?.httpMethod, "DELETE")
        XCTAssertTrue(box.events.contains(.unsubscribed(ideaID: "idea-1")),
                      "expected an .unsubscribed event — got \(box.events)")
    }

    // A failure rolls the flip back and surfaces errorMessage; no event emitted.
    @MainActor
    func testToggleSubscribeRollsBackOnError() async {
        let box = EventBox()
        Feedzzie.onClosedLoopEvent = { box.append($0) }
        // 403 is non-retryable → fails fast; the optimistic flip must roll back.
        let vm = makeVM(idea: makeIdea(subscribed: false), maxRetries: 0)

        state.enqueue(.json(statusCode: 403, string: #"{ "error": "forbidden" }"#))
        await vm.toggleSubscribe()

        XCTAssertFalse(vm.subscribed, "a failed subscribe rolls back to not-subscribed")
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertFalse(box.events.contains(.subscribed(ideaID: "idea-1")),
                       "no event must be emitted on an optimistic rollback")
    }
}

// MARK: - FeedbackListVM autoSubscribeOnVote

@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
final class AutoSubscribeOnVoteTests: XCTestCase {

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

    private let ideasPageJSON = """
    {
      "ideas": [
        { "id": "idea-1", "title": "Dark mode", "description": null, "status": "open",
          "vote_count": 5, "comment_count": 0, "created_at": "2026-06-17T10:00:00.000Z", "topic": null }
      ],
      "total": 1, "hasMore": false,
      "pagination": { "page": 1, "per_page": 20, "total": 1, "total_pages": 1, "has_more": false }
    }
    """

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

    /// Loads the single idea and drains the two batch-seed responses so `idea-1`
    /// starts as not-voted and with a known subscribed flag.
    @MainActor
    private func loadOneIdea(_ vm: FeedbackListVM, seededSubscribed: Bool) async {
        state.enqueue(.json(statusCode: 200, string: ideasPageJSON))
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-1": false } }"#))
        state.enqueue(.json(statusCode: 200, string: "{ \"subscriptions\": { \"idea-1\": \(seededSubscribed) } }"))
        await vm.loadInitial()
    }

    // Flag ON: a successful vote fires a subscribe request + a .subscribed event.
    @MainActor
    func testVoteWithFlagOnIssuesSubscribe() async {
        Feedzzie.config.autoSubscribeOnVote = true
        let box = EventBox()
        Feedzzie.onClosedLoopEvent = { box.append($0) }
        let vm = makeVM()
        await loadOneIdea(vm, seededSubscribed: false)

        state.enqueue(.json(statusCode: 201, string: voteJSON))
        state.enqueue(.json(statusCode: 200, string: #"{ "subscribed": true }"#))
        await vm.toggleVote(vm.ideas[0])

        let subReq = state.capturedRequests.first { $0.url?.path == subscribePath }
        XCTAssertNotNil(subReq, "auto-subscribe must fire a subscribe request when the flag is on")
        XCTAssertEqual(subReq?.httpMethod, "POST")
        XCTAssertTrue(vm.isSubscribed(vm.ideas[0]), "the idea is now marked subscribed")
        XCTAssertTrue(box.events.contains(.subscribed(ideaID: "idea-1")),
                      "expected a .subscribed event — got \(box.events)")
    }

    // Flag OFF: a successful vote does NOT fire a subscribe request or event.
    @MainActor
    func testVoteWithFlagOffDoesNotSubscribe() async {
        Feedzzie.config.autoSubscribeOnVote = false
        let box = EventBox()
        Feedzzie.onClosedLoopEvent = { box.append($0) }
        let vm = makeVM()
        await loadOneIdea(vm, seededSubscribed: false)

        state.enqueue(.json(statusCode: 201, string: voteJSON))
        await vm.toggleVote(vm.ideas[0])

        let subReq = state.capturedRequests.first { $0.url?.path == subscribePath }
        XCTAssertNil(subReq, "auto-subscribe must not fire when the flag is off")
        XCTAssertFalse(box.events.contains(.subscribed(ideaID: "idea-1")),
                       "no .subscribed event when the flag is off")
        XCTAssertTrue(vm.hasVoted(vm.ideas[0]), "the vote itself still succeeded")
    }

    // Flag ON but already subscribed: no redundant subscribe request is issued.
    @MainActor
    func testVoteWithFlagOnSkipsWhenAlreadySubscribed() async {
        Feedzzie.config.autoSubscribeOnVote = true
        let box = EventBox()
        Feedzzie.onClosedLoopEvent = { box.append($0) }
        let vm = makeVM()
        await loadOneIdea(vm, seededSubscribed: true)

        state.enqueue(.json(statusCode: 201, string: voteJSON))
        await vm.toggleVote(vm.ideas[0])

        let subReq = state.capturedRequests.first { $0.url?.path == subscribePath }
        XCTAssertNil(subReq, "no redundant subscribe when the idea is already subscribed")
        XCTAssertFalse(box.events.contains(.subscribed(ideaID: "idea-1")),
                       "no duplicate .subscribed event when already subscribed")
    }
}
