import XCTest
@testable import Feedzzie

/// The closed loop ("you asked, we built") is hidden and internal
/// (`FeedzzieConfig.closedLoop == .hide`): nothing is shown for it and the
/// `/subscribe`, `/subscriptions/batch` and `/changelog` routes, which the server
/// does not have, are never called. Only these tests flip the setting to `.show`,
/// which restores the full behaviour.
@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
final class ClosedLoopHiddenTests: XCTestCase {

    private var state: MockURLProtocolState!
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var store: SubscriptionStore!

    private let votesBatchPath = "/api/widget/votes/batch"
    private let subscriptionsBatchPath = "/api/widget/subscriptions/batch"
    private let changelogPath = "/api/widget/changelog"

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
        suiteName = temporarySuiteName()
        defaults = UserDefaults(suiteName: suiteName)!
        store = SubscriptionStore(defaults: defaults)
        MainActor.assumeIsolated { Feedzzie.config = FeedzzieConfig() }
    }

    override func tearDown() {
        state.unregister()
        state = nil
        store = nil
        defaults = nil
        suiteName = nil
        MainActor.assumeIsolated {
            Feedzzie.config = FeedzzieConfig()
            Feedzzie.reset()
        }
        super.tearDown()
    }

    // MARK: Helpers

    private var paths: [String] { state.capturedRequests.compactMap { $0.url?.path } }

    private func makeClient() -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: 0
        )
    }

    /// The runtime of these tests, with "Updates on your ideas" kept in
    /// memory (`updates`).
    @MainActor
    private func installRuntime(updates: FZIdeaUpdatesReader? = nil) {
        Feedzzie.runtime = Feedzzie.Runtime(
            apiKey: "fz_pub_test",
            baseURL: URL(string: "https://feedzzie.test")!,
            client: makeClient(),
            identity: AnonymousIdentity(service: "com.feedzzie.test.\(UUID().uuidString)", account: "anon"),
            store: store,
            updates: updates ?? FZIdeaUpdatesReader(
                store: IdeaUpdateStore(defaults: nil),
                sent: SentIdeaStore(defaults: nil),
                pending: PendingIdeaStore(defaults: nil),
                moderation: BoardModerationStore(defaults: nil)
            )
        )
    }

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

    private let changelogJSON = """
    {
      "entries": [
        { "id": "idea-1", "title": "Dark mode", "description": null, "status": "shipped",
          "vote_count": 3, "comment_count": 0, "created_at": "2026-05-01T10:00:00.000Z",
          "shipped_at": "2026-06-17T10:00:00.000Z", "release_note": "Shipped", "topic": null }
      ],
      "pagination": { "page": 1, "per_page": 20, "total": 1, "total_pages": 1, "has_more": false }
    }
    """

    private let voteJSON = #"{ "vote": { "id": "v1", "idea_id": "idea-1", "anonymous_id": "anon-1" } }"#

    private func makeIdea() -> Idea {
        Idea(
            id: "idea-1",
            title: "Dark mode",
            status: .open,
            voteCount: 5,
            commentCount: 0,
            createdAt: .now
        )
    }

    // MARK: Default

    @MainActor
    func testClosedLoopIsHiddenByDefault() {
        XCTAssertEqual(FeedzzieConfig().closedLoop, .hide)
        XCTAssertEqual(Feedzzie.config.closedLoop, .hide)
        XCTAssertFalse(Feedzzie.isClosedLoopEnabled)
    }

    // MARK: Hidden → nothing shown, endpoints not called

    @MainActor
    func testLoadInitialDoesNotCallSubscriptionsBatchNorChangelogWhenHidden() async {
        // A followed + shipped idea exists locally, so the badge *would* show
        // if the loop were on.
        store.markSubscribed("idea-1")
        let vm = FeedbackListVM(client: makeClient(), anonymousID: "anon-1", store: store)
        state.enqueue(.json(statusCode: 200, string: ideasPageJSON))
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-1": false } }"#))

        await vm.loadInitial()

        XCTAssertEqual(vm.ideas.map(\.id), ["idea-1"], "the list itself still loads")
        XCTAssertFalse(paths.contains(subscriptionsBatchPath), "no /subscriptions/batch while hidden — got \(paths)")
        XCTAssertFalse(paths.contains(changelogPath), "no /changelog while hidden — got \(paths)")
        XCTAssertEqual(paths, ["/api/widget/ideas", votesBatchPath], "only the ideas page and the votes seed")
        XCTAssertTrue(vm.subscribedByIdeaID.isEmpty)
        XCTAssertEqual(vm.pendingUpdatesCount, 0)
        XCTAssertFalse(vm.showsUpdatesBell, "the updates bell is not shown while hidden")
    }

    @MainActor
    func testLoadMoreDoesNotCallSubscriptionsBatchWhenHidden() async {
        let vm = FeedbackListVM(client: makeClient(), anonymousID: "anon-1", store: store, perPage: 1)
        state.enqueue(.json(statusCode: 200, string: """
        {
          "ideas": [
            { "id": "idea-1", "title": "A", "description": null, "status": "open",
              "vote_count": 1, "comment_count": 0, "created_at": "2026-06-17T10:00:00.000Z", "topic": null }
          ],
          "total": 2, "hasMore": true,
          "pagination": { "page": 1, "per_page": 1, "total": 2, "total_pages": 2, "has_more": true }
        }
        """))
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-1": false } }"#))
        await vm.loadInitial()
        state.enqueue(.json(statusCode: 200, string: """
        {
          "ideas": [
            { "id": "idea-2", "title": "B", "description": null, "status": "open",
              "vote_count": 1, "comment_count": 0, "created_at": "2026-06-17T10:00:00.000Z", "topic": null }
          ],
          "total": 2, "hasMore": false,
          "pagination": { "page": 2, "per_page": 1, "total": 2, "total_pages": 2, "has_more": false }
        }
        """))
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-2": false } }"#))
        await vm.loadMore()

        XCTAssertEqual(vm.ideas.map(\.id), ["idea-1", "idea-2"])
        XCTAssertFalse(paths.contains(subscriptionsBatchPath), "got \(paths)")
        XCTAssertFalse(paths.contains(changelogPath), "got \(paths)")
    }

    /// Since 0.4.0 they read "Updates on your ideas", which the closed
    /// loop's switch does not govern: a subscription is not followed, and no
    /// `/changelog` request goes out.
    @MainActor
    func testPendingUpdatesAPIsReturnEmptyWithoutRequestWhenHidden() async throws {
        installRuntime()
        store.markSubscribed("idea-1")

        let pending = try await Feedzzie.pendingUpdates()
        let marked = await Feedzzie.markUpdatesSeenAsync()

        XCTAssertTrue(pending.isEmpty)
        XCTAssertTrue(marked.isEmpty)
        XCTAssertEqual(state.requestCount, 0, "no /changelog request while hidden")
    }

    /// `ChangelogView`, `ChangelogScreen` and `makeChangelogViewController()` all
    /// load through `ChangelogVM(perPage:)` against the live runtime.
    @MainActor
    func testChangelogViewModelDoesNotCallChangelogWhenHidden() async {
        installRuntime()
        state.enqueue(.json(statusCode: 200, string: changelogJSON))
        let vm = ChangelogVM()

        await vm.load()

        XCTAssertEqual(state.requestCount, 0, "no /changelog request while hidden — got \(paths)")
        XCTAssertTrue(vm.entries.isEmpty)
        XCTAssertTrue(vm.isEmpty, "the changelog shows its empty state while hidden")
        XCTAssertNil(vm.errorMessage)
    }

    /// Everything a person does on the board, with the default config.
    @MainActor
    func testAWholeBoardSessionNeverReachesTheMissingRoutes() async {
        store.markSubscribed("idea-1")
        let vm = FeedbackListVM(client: makeClient(), anonymousID: "anon-1", store: store)
        state.enqueue(.json(statusCode: 200, string: ideasPageJSON))
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-1": false } }"#))
        await vm.loadInitial()

        state.enqueue(.json(statusCode: 201, string: voteJSON))
        await vm.toggleVote(vm.ideas[0])
        state.enqueue(.json(statusCode: 200, string: #"{ "success": true }"#))
        await vm.toggleVote(vm.ideas[0])
        state.enqueue(.json(statusCode: 201, string: """
        { "idea": { "id": "new-1", "title": "Widgets", "description": null, "status": "open",
          "vote_count": 0, "comment_count": 0, "created_at": "2026-06-17T10:00:00.000Z", "topic": null } }
        """))
        _ = await vm.submitIdea(title: "Widgets", description: nil, email: nil)
        await vm.loadPendingUpdates()
        vm.markUpdatesSeen()
        let detail = IdeaDetailVM(idea: makeIdea(), client: makeClient(), anonymousID: "anon-1", store: store)
        await detail.toggleVote(on: vm)
        await detail.loadInitial()
        await ChangelogVM(client: makeClient()).load()

        XCTAssertFalse(paths.isEmpty)
        XCTAssertFalse(paths.contains { $0.hasSuffix("/subscribe") }, "got \(paths)")
        XCTAssertFalse(paths.contains(subscriptionsBatchPath), "got \(paths)")
        XCTAssertFalse(paths.contains(changelogPath), "got \(paths)")
        XCTAssertFalse(detail.showsSubscribeControl)
        XCTAssertFalse(vm.showsUpdatesBell)
    }

    @MainActor
    func testDetailSubscribeControlIsHiddenByDefault() {
        let client = makeClient()
        let vm = IdeaDetailVM(idea: makeIdea(), client: client, anonymousID: "anon-1", store: store)
        XCTAssertFalse(vm.showsSubscribeControl, "the detail bell is not shown while hidden")
    }

    @MainActor
    func testAutoSubscribeOnVoteIsInertWhenHidden() async {
        Feedzzie.config.autoSubscribeOnVote = true
        let vm = FeedbackListVM(client: makeClient(), anonymousID: "anon-1", store: store)
        state.enqueue(.json(statusCode: 200, string: ideasPageJSON))
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-1": false } }"#))
        await vm.loadInitial()

        state.enqueue(.json(statusCode: 201, string: voteJSON))
        await vm.toggleVote(vm.ideas[0])

        XCTAssertTrue(vm.hasVoted(vm.ideas[0]), "the vote itself still succeeds")
        XCTAssertFalse(paths.contains { $0.hasSuffix("/subscribe") }, "no subscribe request while hidden — got \(paths)")
    }

    // MARK: Shown → the loop is back

    @MainActor
    func testLoadInitialCallsSubscriptionsBatchAndChangelogWhenShown() async {
        Feedzzie.config.closedLoop = .show
        store.markSubscribed("idea-1")
        let vm = FeedbackListVM(client: makeClient(), anonymousID: "anon-1", store: store)
        state.enqueue(.json(statusCode: 200, string: ideasPageJSON))
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-1": false } }"#))
        state.enqueue(.json(statusCode: 200, string: #"{ "subscriptions": { "idea-1": true } }"#))
        state.enqueue(.json(statusCode: 200, string: changelogJSON))

        await vm.loadInitial()

        XCTAssertEqual(paths, ["/api/widget/ideas", votesBatchPath, subscriptionsBatchPath, changelogPath])
        XCTAssertTrue(vm.isSubscribed(vm.ideas[0]))
        XCTAssertEqual(vm.pendingUpdatesCount, 1)
        XCTAssertTrue(vm.showsUpdatesBell)
    }

    @MainActor
    func testDetailSubscribeControlIsShownWhenEnabled() {
        Feedzzie.config.closedLoop = .show
        let vm = IdeaDetailVM(idea: makeIdea(), client: makeClient(), anonymousID: "anon-1", store: store)
        XCTAssertTrue(vm.showsSubscribeControl)
    }

    @MainActor
    func testChangelogViewModelFetchesChangelogWhenShown() async {
        Feedzzie.config.closedLoop = .show
        installRuntime()
        state.enqueue(.json(statusCode: 200, string: changelogJSON))
        let vm = ChangelogVM()

        await vm.load()

        XCTAssertEqual(paths, [changelogPath])
        XCTAssertEqual(vm.entries.map(\.id), ["idea-1"])
    }

    /// The closed loop shown or not, `pendingUpdates()` never asks the
    /// changelog: it reads the ideas the user follows by id.
    @MainActor
    func testPendingUpdatesNeverFetchesTheChangelogWhenShown() async throws {
        Feedzzie.config.closedLoop = .show
        let reader = FZIdeaUpdatesReader(
            store: IdeaUpdateStore(defaults: nil),
            sent: SentIdeaStore(defaults: nil),
            pending: PendingIdeaStore(defaults: nil),
            moderation: BoardModerationStore(defaults: nil)
        )
        reader.follow(vote: "idea-1", status: .planned)
        installRuntime(updates: reader)
        store.markSubscribed("idea-1")
        state.enqueue(.json(statusCode: 200, string: ideasPageJSON))

        let pending = try await Feedzzie.pendingUpdates()

        XCTAssertTrue(pending.isEmpty, "idea-1 is open, not past planned")
        XCTAssertEqual(paths, ["/api/widget/ideas"])
        XCTAssertFalse(paths.contains(changelogPath))
    }
}
