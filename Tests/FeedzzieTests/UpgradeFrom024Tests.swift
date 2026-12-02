import Security
import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.3.0 made `AnonymousIdentity` internal and left what it keeps
/// exactly where 0.2.4 left it. Each test seeds a device as 0.2.4 wrote it, by
/// the literal keys, and reads it back through 0.3.0.
final class UpgradeFrom024Tests: XCTestCase {

    // MARK: - The anonymous id

    func testTheIdentityKeepsTheKeychainItemOf024() {
        let identity = Mirror(reflecting: AnonymousIdentity())
        XCTAssertEqual(identity.descendant("service") as? String, "com.feedzzie.sdk")
        XCTAssertEqual(identity.descendant("account") as? String, "anonymous_id")
    }

    /// The id a device already has, written by the query 0.2.4 used, is the one
    /// the board sends: the person's votes hang on it on the server.
    @MainActor
    func testAnIDStoredBy024AsksForTheSameVotes() async throws {
        let service = "com.feedzzie.test.\(UUID().uuidString)"
        let account = "anonymous_id"
        let identity = AnonymousIdentity(service: service, account: account)
        defer { identity.reset() }
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data("id-from-0.2.4".utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw XCTSkip("Keychain unavailable in this host environment (status \(status))")
        }
        XCTAssertEqual(identity.currentID(), "id-from-0.2.4")

        let state = MockURLProtocolState()
        defer { state.unregister() }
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
            identity: identity,
            store: SubscriptionStore(defaults: UserDefaults(suiteName: temporarySuiteName())!)
        )
        defer { Feedzzie.reset() }
        state.enqueue(.json(statusCode: 200, string: """
        { "ideas": [{ "id": "idea-1", "title": "Dark mode", "description": null, "status": "open",
          "vote_count": 5, "comment_count": 0, "created_at": "2026-06-17T10:00:00.000Z", "topic": null }],
          "total": 1, "hasMore": false }
        """))
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-1": true } }"#))

        let board = FeedbackListVM()
        await board.loadInitial()

        let batch = try XCTUnwrap(state.capturedRequests.first { $0.url?.path == "/api/widget/votes/batch" })
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(batch.httpBody)) as? [String: Any])
        XCTAssertEqual(body["anonymous_id"] as? String, "id-from-0.2.4")
        XCTAssertTrue(board.hasVoted(board.ideas[0]))
    }

    // MARK: - The `com.feedzzie.sdk` suite

    /// In a temporary folder: the suite's name is what this checks, and the
    /// test does not write the person's own `com.feedzzie.sdk`.
    func testTheStoresStillOpenTheSuiteOf024() {
        let folder = TemporaryDefaults.makeFolder()
        let suiteName = TemporaryDefaults.suite(named: "com.feedzzie.sdk", in: folder)
        let runFolder = SubscriptionStore.suiteFolder
        SubscriptionStore.suiteFolder = folder
        addTeardownBlock {
            SubscriptionStore.suiteFolder = runFolder
            TemporaryDefaults.remove(suite: suiteName, in: folder)
        }
        let key = "com.feedzzie.test.\(UUID().uuidString)"

        SubscriptionStore.defaultSuite().set(true, forKey: key)

        XCTAssertEqual(UserDefaults(suiteName: suiteName)?.object(forKey: key) as? Bool, true)
    }

    /// With no folder, as in every app, the SDK opens the suite 0.2.4 shipped
    /// by its name. Only the name is checked: opening that suite would write
    /// the person's own `com.feedzzie.sdk`.
    func testAnAppOpensTheSuiteOf024ByItsName() {
        XCTAssertEqual(SubscriptionStore.suiteName(in: nil), "com.feedzzie.sdk")
    }

    private func seededDefaults() -> UserDefaults {
        UserDefaults(suiteName: temporarySuiteName())!
    }

    @MainActor
    func testTheModerationOf024ReadsBack() {
        let defaults = seededDefaults()
        defaults.set(["idea-reported"], forKey: "com.feedzzie.sdk.hiddenIdeaIDs")
        defaults.set(["author-blocked"], forKey: "com.feedzzie.sdk.blockedAuthorRefs")
        defaults.set(["idea-mine"], forKey: "com.feedzzie.sdk.ownIdeaIDs")
        defaults.set(1, forKey: "com.feedzzie.sdk.acceptedRulesVersion")

        let store = BoardModerationStore(defaults: defaults)

        XCTAssertEqual(store.hiddenIdeaIDs, ["idea-reported"])
        XCTAssertEqual(store.blockedAuthorRefs, ["author-blocked"])
        XCTAssertEqual(store.ownIdeaIDs, ["idea-mine"])
        XCTAssertEqual(store.acceptedRulesVersion, 1)
        XCTAssertFalse(store.needsRulesAcceptance(), "0.3.0 asks for no new agreement")
    }

    /// As 0.2.4's `JSONEncoder` wrote them: `submittedAt` in seconds since 2001.
    @MainActor
    func testThePendingIdeasOf024ReadBack() throws {
        let defaults = seededDefaults()
        defaults.set(
            Data(#"[{"id":"idea-1","title":"Widgets","description":"On the lock screen","submittedAt":815000000}]"#.utf8),
            forKey: "com.feedzzie.sdk.pendingIdeas"
        )

        let store = PendingIdeaStore(defaults: defaults, now: { Date(timeIntervalSinceReferenceDate: 815_000_100) })

        let idea = try XCTUnwrap(store.active().first)
        XCTAssertEqual(idea.id, "idea-1")
        XCTAssertEqual(idea.title, "Widgets")
        XCTAssertEqual(idea.description, "On the lock screen")
        XCTAssertEqual(idea.submittedAt, Date(timeIntervalSinceReferenceDate: 815_000_000))
    }

    func testTheFollowedIdeasOf024ReadBack() {
        let defaults = seededDefaults()
        defaults.set(["idea-followed"], forKey: "com.feedzzie.sdk.subscribedIDs")
        defaults.set(["idea-seen"], forKey: "com.feedzzie.sdk.seenShippedIDs")

        let store = SubscriptionStore(defaults: defaults)

        XCTAssertEqual(store.subscribedIDs(), ["idea-followed"])
        XCTAssertEqual(store.seenShippedIDs(), ["idea-seen"])
    }
}
