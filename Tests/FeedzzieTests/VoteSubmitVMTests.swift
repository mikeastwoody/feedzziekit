import XCTest
@testable import Feedzzie

/// Thread-safe collector for `Feedzzie.onEvent` callbacks (the closure is `@Sendable`).
private final class EventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [Feedzzie.Event] = []
    func append(_ e: Feedzzie.Event) { lock.withLock { _events.append(e) } }
    var events: [Feedzzie.Event] { lock.withLock { _events } }
}

/// Tests for `FeedbackListVM`'s core logic: optimistic voting (flip + rollback),
/// the `allowUndoVote` gate, and the `emailField == .required` submit short-circuit.
/// Uses the VM's internal test seam `init(client:anonymousID:perPage:)` with a
/// `MockURLProtocol`-backed client — no live `Feedzzie.runtime` / Keychain.
@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
final class VoteSubmitVMTests: XCTestCase {

    private var state: MockURLProtocolState!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
    }

    override func tearDown() {
        state.unregister()
        state = nil
        // `Feedzzie.reset()` only nils the runtime; config is global and mutated
        // by these tests, so restore it too. Sync context → assumeIsolated is OK.
        MainActor.assumeIsolated {
            Feedzzie.config = FeedzzieConfig()
            Feedzzie.onEvent = nil
            Feedzzie.reset()
        }
        super.tearDown()
    }

    // MARK: - Helpers

    @MainActor
    private func makeVM(anonymousID: String = "anon-1", maxRetries: Int = 0) -> FeedbackListVM {
        let client = FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: maxRetries
        )
        return FeedbackListVM(client: client, anonymousID: anonymousID)
    }

    private func ideasPageJSON(id: String, voteCount: Int) -> String {
        """
        {
          "ideas": [
            { "id": "\(id)", "title": "Dark mode", "description": null, "status": "open",
              "vote_count": \(voteCount), "comment_count": 0,
              "created_at": "2026-06-17T10:00:00.000Z", "topic": null }
          ],
          "total": 1, "hasMore": false,
          "pagination": { "page": 1, "per_page": 20, "total": 1, "total_pages": 1, "has_more": false }
        }
        """
    }

    private let voteJSON = #"{ "vote": { "id": "v1", "idea_id": "idea-1", "anonymous_id": "anon-1" } }"#
    private let unvoteJSON = #"{ "success": true }"#

    @MainActor
    private func loadOneIdea(_ vm: FeedbackListVM, id: String = "idea-1", voteCount: Int = 5) async {
        state.enqueue(.json(statusCode: 200, string: ideasPageJSON(id: id, voteCount: voteCount)))
        await vm.loadInitial()
    }

    // MARK: - Optimistic voting

    @MainActor
    func testToggleVoteOptimisticallyIncrementsAndPersists() async {
        let vm = makeVM()
        await loadOneIdea(vm, voteCount: 5)
        XCTAssertEqual(vm.ideas.first?.voteCount, 5)
        XCTAssertFalse(vm.hasVoted(vm.ideas[0]))

        state.enqueue(.json(statusCode: 201, string: voteJSON))
        await vm.toggleVote(vm.ideas[0])

        XCTAssertTrue(vm.hasVoted(vm.ideas[0]))
        XCTAssertEqual(vm.ideas.first?.voteCount, 6)
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(state.capturedRequests.last?.url?.path, "/api/widget/votes")
        XCTAssertEqual(state.capturedRequests.last?.httpMethod, "POST")
    }

    @MainActor
    func testToggleVoteRollsBackOnError() async {
        let vm = makeVM(maxRetries: 0)
        await loadOneIdea(vm, voteCount: 5)

        // 403 is non-retryable → fails fast; the optimistic flip must roll back.
        state.enqueue(.json(statusCode: 403, string: #"{ "error": "forbidden" }"#))
        await vm.toggleVote(vm.ideas[0])

        XCTAssertFalse(vm.hasVoted(vm.ideas[0]), "voted flag must roll back")
        XCTAssertEqual(vm.ideas.first?.voteCount, 5, "count must roll back")
        XCTAssertNotNil(vm.errorMessage)
    }

    @MainActor
    func testUnvoteWhenAllowUndoVoteEnabled() async {
        Feedzzie.config.allowUndoVote = true
        let vm = makeVM()
        await loadOneIdea(vm, voteCount: 5)

        state.enqueue(.json(statusCode: 201, string: voteJSON))
        await vm.toggleVote(vm.ideas[0])
        XCTAssertTrue(vm.hasVoted(vm.ideas[0]))
        XCTAssertEqual(vm.ideas.first?.voteCount, 6)

        state.enqueue(.json(statusCode: 200, string: unvoteJSON))
        await vm.toggleVote(vm.ideas[0])
        XCTAssertFalse(vm.hasVoted(vm.ideas[0]))
        XCTAssertEqual(vm.ideas.first?.voteCount, 5)
        XCTAssertEqual(state.capturedRequests.last?.httpMethod, "DELETE")
    }

    @MainActor
    func testNoUnvoteWhenAllowUndoVoteDisabled() async {
        Feedzzie.config.allowUndoVote = true   // enabled first so we can reach a voted state
        let vm = makeVM()
        await loadOneIdea(vm, voteCount: 5)

        state.enqueue(.json(statusCode: 201, string: voteJSON))
        await vm.toggleVote(vm.ideas[0])
        XCTAssertTrue(vm.hasVoted(vm.ideas[0]))
        let requestsAfterVote = state.requestCount

        // Disable undo and tap again — must be a no-op (no DELETE issued).
        Feedzzie.config.allowUndoVote = false
        await vm.toggleVote(vm.ideas[0])
        XCTAssertTrue(vm.hasVoted(vm.ideas[0]), "still voted")
        XCTAssertEqual(vm.ideas.first?.voteCount, 6, "count unchanged")
        XCTAssertEqual(state.requestCount, requestsAfterVote, "no extra request issued")
    }

    // MARK: - Submit gating

    @MainActor
    func testSubmitIdeaRequiredEmailShortCircuitsWithoutRequest() async {
        Feedzzie.config.emailField = .required
        let vm = makeVM()
        let result = await vm.submitIdea(title: "Great idea", description: nil, email: nil)
        XCTAssertNil(result)
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertEqual(state.requestCount, 0, "must not POST when a required email is missing")
    }

    @MainActor
    func testSubmitIdeaWithRequiredEmailProvidedPosts() async {
        Feedzzie.config.emailField = .required
        let vm = makeVM(anonymousID: "anon-xyz")
        state.enqueue(.json(statusCode: 201, string: #"""
        { "idea": { "id": "new-1", "title": "Great idea", "description": null, "status": "open",
          "vote_count": 0, "comment_count": 0, "created_at": "2026-06-17T10:00:00.000Z", "topic": null } }
        """#))

        let result = await vm.submitIdea(title: "Great idea", description: nil, email: "a@b.com")
        XCTAssertNotNil(result)
        XCTAssertEqual(vm.ideas.first?.id, "new-1", "approved idea is prepended")

        let body = state.capturedRequests.last
            .flatMap(\.httpBody)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        XCTAssertEqual(body?["title"] as? String, "Great idea")
        XCTAssertEqual(body?["anonymous_id"] as? String, "anon-xyz")
        XCTAssertEqual(body?["email"] as? String, "a@b.com")
    }

    @MainActor
    func testSubmitIdeaBlankTitleShortCircuits() async {
        let vm = makeVM()
        let result = await vm.submitIdea(title: "   ", description: nil, email: nil)
        XCTAssertNil(result)
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertEqual(state.requestCount, 0)
    }

    // MARK: - 409 / 404 reconciliation (no eager hasVoted probing)

    @MainActor
    func testVote409ReconcilesAsVotedWithoutDoubleCount() async {
        let vm = makeVM()
        await loadOneIdea(vm, voteCount: 5)

        // Server says "already voted" — the flip is correct, but the list count
        // already included this user's vote, so the optimistic +1 must be dropped.
        state.enqueue(.json(statusCode: 409, string: #"{ "error": "already voted" }"#))
        await vm.toggleVote(vm.ideas[0])

        XCTAssertTrue(vm.hasVoted(vm.ideas[0]), "409 on vote means already voted")
        XCTAssertEqual(vm.ideas.first?.voteCount, 5, "optimistic +1 reverted (no double count)")
        XCTAssertNil(vm.errorMessage, "409-reconcile must not surface an error")
    }

    @MainActor
    func testUnvote404ReconcilesAsNotVoted() async {
        Feedzzie.config.allowUndoVote = true
        let vm = makeVM()
        await loadOneIdea(vm, voteCount: 5)

        // Reach voted state via a real vote (count 5 -> 6).
        state.enqueue(.json(statusCode: 201, string: voteJSON))
        await vm.toggleVote(vm.ideas[0])
        XCTAssertEqual(vm.ideas.first?.voteCount, 6)

        // Unvote returns 404 (server had no vote): keep not-voted, drop the -1.
        state.enqueue(.json(statusCode: 404, string: #"{ "error": "not found" }"#))
        await vm.toggleVote(vm.ideas[0])

        XCTAssertFalse(vm.hasVoted(vm.ideas[0]), "404 on unvote means not voted")
        XCTAssertEqual(vm.ideas.first?.voteCount, 6, "optimistic -1 reverted")
        XCTAssertNil(vm.errorMessage, "404-reconcile must not surface an error")
    }

    // MARK: - The email field is the integrator's

    /// Runs `configure`'s `/config` bootstrap against a board with this
    /// `require_email`.
    @MainActor
    private func bootstrap(requireEmail: Bool) async {
        state.enqueue(.json(statusCode: 200, string: """
        { "organization": { "name": "Acme", "slug": "acme" }, "settings": { "require_email": \(requireEmail) } }
        """))
        let client = FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: 0
        )
        await Feedzzie.bootstrapConfigForTesting(using: client).value
    }

    /// `require_email` on never raises what the app left or set.
    @MainActor
    func testRequireEmailOnNeverRaisesTheEmailField() async {
        await bootstrap(requireEmail: true)
        XCTAssertEqual(Feedzzie.config.emailField, .none, "the default stays")
        XCTAssertEqual(state.requestCount, 1, "/config was read")

        Feedzzie.config.emailField = .optional
        await bootstrap(requireEmail: true)
        XCTAssertEqual(Feedzzie.config.emailField, .optional, "an explicit value stays")
    }

    /// `require_email` off is the server's default, so it never lowers an
    /// explicit `.required`: that would make `.required` unreachable.
    @MainActor
    func testRequireEmailOffNeverLowersTheEmailField() async {
        Feedzzie.config.emailField = .required
        await bootstrap(requireEmail: false)
        XCTAssertEqual(Feedzzie.config.emailField, .required)
    }

    // MARK: - Status filter (S3)

    @MainActor
    func testStatusFilterSendsStatusQuery() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: ideasPageJSON(id: "idea-1", voteCount: 3)))
        await vm.setStatusFilter(.open)
        let ideasReq = state.capturedRequests.first { $0.url?.path == "/api/widget/ideas" }
        XCTAssertTrue((ideasReq?.url?.query ?? "").contains("status=open"),
                      "filter must send ?status=open — got \(ideasReq?.url?.query ?? "nil")")
    }

    @MainActor
    func testClearingStatusFilterOmitsStatusQuery() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: ideasPageJSON(id: "idea-1", voteCount: 3)))
        await vm.setStatusFilter(nil)
        let ideasReq = state.capturedRequests.first { $0.url?.path == "/api/widget/ideas" }
        XCTAssertFalse((ideasReq?.url?.query ?? "").contains("status="),
                       "no status param when the filter is nil")
    }

    // MARK: - Analytics events (S1)

    @MainActor
    func testVoteEmitsAnalyticsEvent() async {
        let box = EventBox()
        Feedzzie.onEvent = { box.append($0) }
        let vm = makeVM()
        await loadOneIdea(vm, voteCount: 5)
        state.enqueue(.json(statusCode: 201, string: voteJSON))
        await vm.toggleVote(vm.ideas[0])
        XCTAssertTrue(box.events.contains(.voted(ideaID: "idea-1")),
                      "expected a .voted event — got \(box.events)")
    }

    @MainActor
    func testSubmitEmitsAnalyticsEvent() async {
        let box = EventBox()
        Feedzzie.onEvent = { box.append($0) }
        let vm = makeVM()
        state.enqueue(.json(statusCode: 201, string: #"""
        { "idea": { "id": "new-1", "title": "Hi", "description": null, "status": "open",
          "vote_count": 0, "comment_count": 0, "created_at": "2026-06-17T10:00:00.000Z", "topic": null } }
        """#))
        _ = await vm.submitIdea(title: "Hi", description: nil, email: nil)
        XCTAssertTrue(box.events.contains(.ideaSubmitted(ideaID: "new-1")),
                      "expected an .ideaSubmitted event — got \(box.events)")
    }

    // MARK: - Payment granularity (S4)

    @MainActor
    func testPaymentPerMonthConversions() {
        XCTAssertEqual(Feedzzie.Payment.monthly(9.99).perMonth, 9.99, accuracy: 0.0001)
        XCTAssertEqual(Feedzzie.Payment.yearly(120).perMonth, 10, accuracy: 0.0001)
        XCTAssertEqual(Feedzzie.Payment.weekly(10).perMonth, 10.0 * 52 / 12, accuracy: 0.0001)
    }
}
