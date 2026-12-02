import XCTest
@testable import Feedzzie

/// Tests for the in-app "updates" closed loop (its in-app half):
/// - `SubscriptionStore` persistence (followed + seen sets),
/// - `Feedzzie.pendingUpdates()` / `markUpdatesSeen()` crossing the local store
///   with the changelog feed,
/// - subscribe/unsubscribe wiring into the store (static API + `IdeaDetailVM`),
/// - `FeedbackListVM.loadPendingUpdates()` driving the badge count.
/// Reuses `MockURLProtocol`.

// MARK: - Shared changelog fixtures

private enum ChangelogJSON {
    static func entry(_ id: String) -> String {
        """
        { "id": "\(id)", "title": "Idea \(id)", "description": null, "status": "shipped",
          "vote_count": 3, "comment_count": 0, "created_at": "2026-05-01T10:00:00.000Z",
          "shipped_at": "2026-06-17T10:00:00.000Z", "release_note": "Note \(id)", "topic": null }
        """
    }

    static func response(_ ids: [String]) -> String {
        """
        {
          "entries": [ \(ids.map(entry).joined(separator: ",\n")) ],
          "pagination": { "page": 1, "per_page": 20, "total": \(ids.count), "total_pages": 1, "has_more": false }
        }
        """
    }
}

// MARK: - SubscriptionStore (pure persistence, no network / no MainActor)

final class SubscriptionStoreTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!
    private var store: SubscriptionStore!

    override func setUp() {
        super.setUp()
        suiteName = temporarySuiteName()
        defaults = UserDefaults(suiteName: suiteName)!
        store = SubscriptionStore(defaults: defaults)
    }

    override func tearDown() {
        store = nil
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    // mark / unmark subscribed round-trips.
    func testSubscribedRoundTrips() {
        XCTAssertTrue(store.subscribedIDs().isEmpty, "fresh suite starts empty")
        store.markSubscribed("a")
        store.markSubscribed("b")
        XCTAssertEqual(store.subscribedIDs(), ["a", "b"])
        store.markUnsubscribed("a")
        XCTAssertEqual(store.subscribedIDs(), ["b"], "unmarking removes only that id")
    }

    // markSubscribed is idempotent (set semantics).
    func testMarkSubscribedIsIdempotent() {
        store.markSubscribed("a")
        store.markSubscribed("a")
        XCTAssertEqual(store.subscribedIDs(), ["a"])
    }

    // A second store over the same suite sees the persisted value (relaunch).
    func testSubscribedPersistsAcrossInstances() {
        store.markSubscribed("a")
        let reopened = SubscriptionStore(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertEqual(reopened.subscribedIDs(), ["a"], "state survives a fresh store instance")
    }

    // seen-shipped set unions and round-trips.
    func testSeenShippedRoundTrips() {
        XCTAssertTrue(store.seenShippedIDs().isEmpty)
        store.markSeenShipped(["x", "y"])
        XCTAssertEqual(store.seenShippedIDs(), ["x", "y"])
        store.markSeenShipped(["y", "z"]) // overlapping — union, no duplicates
        XCTAssertEqual(store.seenShippedIDs(), ["x", "y", "z"])
    }

    // Empty markSeenShipped is a no-op.
    func testMarkSeenShippedEmptyIsNoOp() {
        store.markSeenShipped([])
        XCTAssertTrue(store.seenShippedIDs().isEmpty)
    }

    // The two sets are independent — unsubscribing never touches "seen".
    func testSubscribedAndSeenAreIndependent() {
        store.markSubscribed("a")
        store.markSeenShipped(["a"])
        store.markUnsubscribed("a")
        XCTAssertTrue(store.subscribedIDs().isEmpty)
        XCTAssertEqual(store.seenShippedIDs(), ["a"], "unsubscribing must not clear the seen set")
    }
}

// MARK: - Feedzzie.pendingUpdates() / markUpdatesSeen()

/// Since 0.4.0 they read the device's own record of the ideas the user sent
/// or voted on ("Updates on your ideas", ``FZIdeaUpdatesReader``), never the
/// changelog, whatever the closed loop's switch says.
@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
final class PendingUpdatesAPITests: XCTestCase {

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
            Feedzzie.reset()
        }
        super.tearDown()
    }

    @MainActor
    private func makeReader() -> FZIdeaUpdatesReader {
        FZIdeaUpdatesReader(
            store: IdeaUpdateStore(defaults: nil),
            sent: SentIdeaStore(defaults: nil),
            pending: PendingIdeaStore(defaults: nil),
            moderation: BoardModerationStore(defaults: nil)
        )
    }

    @MainActor
    private func installRuntime(_ reader: FZIdeaUpdatesReader) {
        let client = FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: 0
        )
        Feedzzie.runtime = Feedzzie.Runtime(
            apiKey: "fz_pub_test",
            baseURL: URL(string: "https://feedzzie.test")!,
            client: client,
            identity: AnonymousIdentity(service: "com.feedzzie.test.\(UUID().uuidString)", account: "anon"),
            store: SubscriptionStore(defaults: UserDefaults(suiteName: temporarySuiteName())!),
            updates: reader
        )
    }

    /// `GET /ideas?ids=` listing each idea of `statuses` with its status.
    private static func ideas(_ statuses: [(String, String)]) -> String {
        let rows = statuses.map { id, status in
            """
            { "id": "\(id)", "title": "Idea \(id)", "description": null, "status": "\(status)",
              "vote_count": 3, "comment_count": 0, "created_at": "2026-05-01T10:00:00.000Z", "topic": null }
            """
        }
        return #"{ "ideas": [\#(rows.joined(separator: ","))], "total": \#(rows.count), "hasMore": false }"#
    }

    // Two ideas followed, one moved forward since it was seen: exactly that
    // one, unread; markUpdatesSeen() then marks it read, with no request.
    @MainActor
    func testPendingUpdatesReturnsTheFollowedIdeasWithNewsThenClears() async throws {
        let reader = makeReader()
        reader.follow(vote: "a", status: .open)
        reader.follow(vote: "b", status: .shipped)
        installRuntime(reader)

        state.enqueue(.json(statusCode: 200, string: Self.ideas([("a", "shipped"), ("b", "shipped")])))
        let pending = try await Feedzzie.pendingUpdates()
        XCTAssertEqual(pending.map(\.ideaID), ["a"], "only the idea that moved since it was seen")
        XCTAssertEqual(state.capturedRequests.map { $0.url?.path }, ["/api/widget/ideas"], "never the changelog")

        let markedSeen = await Feedzzie.markUpdatesSeenAsync()
        XCTAssertEqual(markedSeen, pending.map(\.id), "marks the unread notifications read")

        let after = try await Feedzzie.pendingUpdates()
        XCTAssertTrue(after.isEmpty, "after markUpdatesSeen the badge clears")
        XCTAssertEqual(state.requestCount, 1, "within the minute it reads nothing again")
    }

    // An idea nobody followed never qualifies, and with nothing followed
    // nothing is asked.
    @MainActor
    func testPendingUpdatesIgnoresIdeasNotFollowed() async throws {
        installRuntime(makeReader())
        let pending = try await Feedzzie.pendingUpdates()
        XCTAssertTrue(pending.isEmpty)
        XCTAssertEqual(state.requestCount, 0)
    }

    // pendingUpdates() surfaces the not-configured error when there is no runtime.
    @MainActor
    func testPendingUpdatesThrowsWhenNotConfigured() async {
        Feedzzie.reset() // ensure no runtime
        do {
            _ = try await Feedzzie.pendingUpdates()
            XCTFail("expected notConfigured")
        } catch let error as Feedzzie.ConfigurationError {
            XCTAssertEqual(error, .notConfigured)
        } catch {
            XCTFail("expected ConfigurationError.notConfigured, got \(error)")
        }
    }
}

// MARK: - subscribe / unsubscribe wiring into the store

@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
final class SubscribeStoreWiringTests: XCTestCase {

    private var state: MockURLProtocolState!
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var store: SubscriptionStore!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
        suiteName = temporarySuiteName()
        defaults = UserDefaults(suiteName: suiteName)!
        store = SubscriptionStore(defaults: defaults)
    }

    override func tearDown() {
        state.unregister()
        state = nil
        store = nil
        defaults = nil
        suiteName = nil
        MainActor.assumeIsolated {
            Feedzzie.onEvent = nil
            Feedzzie.reset()
        }
        super.tearDown()
    }

    private func makeClient() -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: 0
        )
    }

    @MainActor
    private func installRuntime() {
        Feedzzie.runtime = Feedzzie.Runtime(
            apiKey: "fz_pub_test",
            baseURL: URL(string: "https://feedzzie.test")!,
            client: makeClient(),
            identity: AnonymousIdentity(service: "com.feedzzie.test.\(UUID().uuidString)", account: "anon"),
            store: store
        )
    }

    // The static Feedzzie.subscribe / unsubscribe update the local followed set
    // synchronously (optimistically), independent of the fire-and-forget request.
    @MainActor
    func testStaticSubscribeUnsubscribeUpdatesStore() async {
        installRuntime()
        XCTAssertFalse(store.subscribedIDs().contains("idea-1"))

        state.enqueue(.json(statusCode: 200, string: #"{ "subscribed": true }"#))
        Feedzzie.subscribe(ideaID: "idea-1")
        XCTAssertTrue(store.subscribedIDs().contains("idea-1"), "subscribe records the idea locally")

        state.enqueue(.json(statusCode: 200, string: #"{ "subscribed": false }"#))
        Feedzzie.unsubscribe(ideaID: "idea-1")
        XCTAssertFalse(store.subscribedIDs().contains("idea-1"), "unsubscribe removes it locally")
    }

    // IdeaDetailVM.toggleSubscribe mirrors its optimistic flip into the store.
    @MainActor
    func testDetailToggleSubscribeUpdatesStore() async {
        let idea = Idea(id: "idea-9", title: "Dark mode", status: .open,
                        voteCount: 1, commentCount: 0, createdAt: .now, subscribed: false)
        let vm = IdeaDetailVM(idea: idea, client: makeClient(), anonymousID: "anon", store: store)

        state.enqueue(.json(statusCode: 200, string: #"{ "subscribed": true }"#))
        await vm.toggleSubscribe()
        XCTAssertTrue(vm.subscribed)
        XCTAssertTrue(store.subscribedIDs().contains("idea-9"), "subscribing records the follow locally")

        state.enqueue(.json(statusCode: 200, string: #"{ "subscribed": false }"#))
        await vm.toggleSubscribe()
        XCTAssertFalse(vm.subscribed)
        XCTAssertFalse(store.subscribedIDs().contains("idea-9"), "unsubscribing clears the local follow")
    }

    // On a failed toggle the store rolls back with the optimistic flip (stays consistent).
    @MainActor
    func testDetailToggleSubscribeRollsBackStoreOnError() async {
        let idea = Idea(id: "idea-9", title: "Dark mode", status: .open,
                        voteCount: 1, commentCount: 0, createdAt: .now, subscribed: false)
        let vm = IdeaDetailVM(idea: idea, client: makeClient(), anonymousID: "anon", store: store)

        state.enqueue(.json(statusCode: 403, string: #"{ "error": "forbidden" }"#))
        await vm.toggleSubscribe()

        XCTAssertFalse(vm.subscribed, "flip rolled back")
        XCTAssertFalse(store.subscribedIDs().contains("idea-9"),
                       "the store rolled back with the UI — no phantom local follow")
    }
}

// MARK: - FeedbackListVM.loadPendingUpdates drives the badge

@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
final class FeedbackListPendingUpdatesTests: XCTestCase {

    private var state: MockURLProtocolState!
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var store: SubscriptionStore!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
        suiteName = temporarySuiteName()
        defaults = UserDefaults(suiteName: suiteName)!
        store = SubscriptionStore(defaults: defaults)
        MainActor.assumeIsolated { Feedzzie.config.closedLoop = .show }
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

    private func makeClient() -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: 0
        )
    }

    // loadPendingUpdates sets the count to the followed-unseen-shipped ideas;
    // markUpdatesSeen then zeroes it and persists the seen ids.
    @MainActor
    func testLoadPendingUpdatesSetsCountThenMarkSeenClears() async {
        store.markSubscribed("a")
        store.markSubscribed("b")
        store.markSeenShipped(["a"]) // a already seen
        let vm = FeedbackListVM(client: makeClient(), anonymousID: "anon", store: store)

        state.enqueue(.json(statusCode: 200, string: ChangelogJSON.response(["a", "b", "c"])))
        await vm.loadPendingUpdates()
        XCTAssertEqual(vm.pendingUpdatesCount, 1, "only b is followed, unseen, shipped")

        vm.markUpdatesSeen() // deterministic, no network
        XCTAssertEqual(vm.pendingUpdatesCount, 0, "badge clears")
        XCTAssertTrue(store.seenShippedIDs().contains("b"), "b persisted as seen")

        // A subsequent refresh stays at zero (b is now seen).
        state.enqueue(.json(statusCode: 200, string: ChangelogJSON.response(["a", "b", "c"])))
        await vm.loadPendingUpdates()
        XCTAssertEqual(vm.pendingUpdatesCount, 0, "seen ships do not reappear")
    }

    // Without a store (and no runtime) loadPendingUpdates is a no-op AND issues
    // no changelog request — this is what keeps the pre-existing loadInitial
    // tests untouched.
    @MainActor
    func testLoadPendingUpdatesNoOpsWithoutStore() async {
        let vm = FeedbackListVM(client: makeClient(), anonymousID: "anon") // no store injected
        await vm.loadPendingUpdates()
        XCTAssertEqual(vm.pendingUpdatesCount, 0)
        XCTAssertEqual(state.requestCount, 0, "no store → no changelog fetch")
    }
}
