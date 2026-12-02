import XCTest
@testable import Feedzzie

// MARK: - JSON Fixtures

private enum F2Fixtures {

    // MARK: Config with a real logo_url (item 1 — guards the acronym-key fix)

    static let configWithLogoURL = """
    {
      "organization": {
        "name": "Acme",
        "slug": "acme",
        "logo_url": "https://cdn.feedzzie.com/logos/acme.png"
      },
      "settings": {
        "is_enabled": true,
        "primary_color": "#6366f1",
        "position": "bottom-right",
        "button_text": "Feedback",
        "show_branding": true,
        "require_email": false,
        "allow_anonymous_votes": true,
        "allow_anonymous_submissions": true,
        "branding": null
      }
    }
    """

    static let configWithNullLogoURL = """
    {
      "organization": { "name": "Acme", "slug": "acme", "logo_url": null },
      "settings": {
        "is_enabled": true,
        "primary_color": "#6366f1",
        "position": "bottom-right",
        "button_text": "Feedback",
        "show_branding": true,
        "require_email": false,
        "allow_anonymous_votes": true,
        "allow_anonymous_submissions": true,
        "branding": null
      }
    }
    """

    // MARK: Comments list (item 2)

    /// Three comments: one with is_admin true, one with parent_id, one with author_name null.
    static let commentsPageOneJSON = """
    {
      "comments": [
        {
          "id": "comment-1",
          "content": "Great idea!",
          "author_name": "Ada Lovelace",
          "is_admin": false,
          "parent_id": null,
          "created_at": "2026-06-17T10:00:00.000Z"
        },
        {
          "id": "comment-2",
          "content": "We are working on this!",
          "author_name": "TeamFeedzzie",
          "is_admin": true,
          "parent_id": null,
          "created_at": "2026-06-17T11:00:00.000Z"
        },
        {
          "id": "comment-3",
          "content": "Reply to Ada",
          "author_name": null,
          "is_admin": false,
          "parent_id": "comment-1",
          "created_at": "2026-06-17T12:00:00.000Z"
        }
      ],
      "pagination": {
        "page": 1,
        "per_page": 20,
        "total": 3,
        "total_pages": 1,
        "has_more": false
      }
    }
    """

    /// A comment payload that deliberately has no anonymous_id — confirms the
    /// type structurally cannot carry such a field (decoding must succeed).
    static let commentWithoutAnonymousIDJSON = """
    {
      "id": "comment-priv",
      "content": "No anon id here",
      "author_name": null,
      "is_admin": false,
      "parent_id": null,
      "created_at": "2026-06-17T09:00:00.000Z"
    }
    """

    // MARK: Post comment — not pending (item 3a)

    static let postCommentNotPendingJSON = """
    {
      "comment": {
        "id": "comment-new",
        "content": "My first comment",
        "author_name": "Ada Lovelace",
        "is_admin": false,
        "parent_id": null,
        "created_at": "2026-06-17T13:00:00.000Z"
      },
      "pending": false
    }
    """

    // MARK: Post comment — pending (item 3b)

    static let postCommentPendingJSON = """
    {
      "comment": {
        "id": "comment-pending",
        "content": "Awaiting review",
        "author_name": null,
        "is_admin": false,
        "parent_id": null,
        "created_at": "2026-06-17T14:00:00.000Z"
      },
      "pending": true
    }
    """

    // MARK: Identify response (items 4 & 5)

    static let identifyUserJSON = """
    {
      "user": {
        "id": "user-uuid-1",
        "anonymous_id": "anon-test-123",
        "email": "ada@example.com",
        "name": "Ada Lovelace",
        "custom_id": "cust-001",
        "payment_per_month": 9.99
      }
    }
    """

    static let identifyUserEmailOnlyJSON = """
    {
      "user": {
        "id": "user-uuid-2",
        "anonymous_id": "anon-test-456",
        "email": "grace@example.com",
        "name": null,
        "custom_id": null,
        "payment_per_month": null
      }
    }
    """
}

// MARK: - Helper

private func makeClient(
    state: MockURLProtocolState,
    bundleId: String? = "com.test.FeedzzieTests",
    maxRetries: Int = 0
) -> FeedzzieAPIClient {
    FeedzzieAPIClient(
        baseURL: URL(string: "https://feedzzie.test")!,
        apiKey: "fz_pub_testkey",
        bundleId: bundleId,
        configuration: state.makeConfiguration(),
        maxRetries: maxRetries
    )
}

// MARK: - Item 1: logo_url decode (acronym-key fix guard)

final class ConfigLogoURLTests: XCTestCase {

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

    func testLogoURLDecodesWhenPresent() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.configWithLogoURL))
        let client = makeClient(state: state)
        let config = try await client.config()

        // The decoder uses .convertFromSnakeCase, which transforms logo_url → logoUrl.
        // Without the explicit CodingKeys pin, the synthesised key would be logoURL
        // (capital acronym) and would silently not match — this test locks that fix.
        XCTAssertEqual(
            config.organization.logoURL,
            "https://cdn.feedzzie.com/logos/acme.png",
            "logo_url must decode to a non-nil String when the server provides one"
        )
    }

    func testLogoURLIsNilWhenServerSendsNull() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.configWithNullLogoURL))
        let client = makeClient(state: state)
        let config = try await client.config()

        XCTAssertNil(
            config.organization.logoURL,
            "logo_url: null must decode to nil"
        )
    }

    func testOrganizationNameAndSlugDecodeAlongsideLogo() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.configWithLogoURL))
        let client = makeClient(state: state)
        let config = try await client.config()

        XCTAssertEqual(config.organization.name, "Acme")
        XCTAssertEqual(config.organization.slug, "acme")
    }
}

// MARK: - Item 2: Comments list

final class CommentsListTests: XCTestCase {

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

    func testCommentsDecodesAllThreeComments() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.commentsPageOneJSON))
        let client = makeClient(state: state)
        let result = try await client.comments(ideaId: "idea-abc")

        XCTAssertEqual(result.comments.count, 3)
    }

    func testCommentsDecodesPaginationFields() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.commentsPageOneJSON))
        let client = makeClient(state: state)
        let result = try await client.comments(ideaId: "idea-abc")

        let pagination = try XCTUnwrap(result.pagination)
        XCTAssertEqual(pagination.page, 1)
        XCTAssertEqual(pagination.perPage, 20)
        XCTAssertEqual(pagination.total, 3)
        XCTAssertEqual(pagination.totalPages, 1)
        XCTAssertFalse(pagination.hasMore)
    }

    func testCommentsDecodesIsAdminTrue() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.commentsPageOneJSON))
        let client = makeClient(state: state)
        let result = try await client.comments(ideaId: "idea-abc")

        let adminComment = try XCTUnwrap(result.comments.first(where: { $0.id == "comment-2" }))
        XCTAssertTrue(adminComment.isAdmin, "is_admin: true must map to isAdmin == true")
    }

    func testCommentsDecodesParentId() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.commentsPageOneJSON))
        let client = makeClient(state: state)
        let result = try await client.comments(ideaId: "idea-abc")

        let reply = try XCTUnwrap(result.comments.first(where: { $0.id == "comment-3" }))
        XCTAssertEqual(reply.parentId, "comment-1")
    }

    func testCommentsDecodesNullAuthorName() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.commentsPageOneJSON))
        let client = makeClient(state: state)
        let result = try await client.comments(ideaId: "idea-abc")

        let anonComment = try XCTUnwrap(result.comments.first(where: { $0.id == "comment-3" }))
        XCTAssertNil(anonComment.authorName, "author_name: null must decode to nil")
    }

    func testCommentsHitsCorrectPath() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.commentsPageOneJSON))
        let client = makeClient(state: state)
        _ = try await client.comments(ideaId: "idea-abc")

        let req = try XCTUnwrap(state.capturedRequests.first)
        XCTAssertEqual(req.url?.path, "/api/widget/ideas/idea-abc/comments")
        XCTAssertEqual(req.httpMethod, "GET")
    }

    func testCommentsSendPageAndPerPageQueryParams() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.commentsPageOneJSON))
        let client = makeClient(state: state)
        _ = try await client.comments(ideaId: "idea-abc", page: 2, perPage: 10)

        let req = try XCTUnwrap(state.capturedRequests.first)
        let components = try XCTUnwrap(URLComponents(url: req.url!, resolvingAgainstBaseURL: false))
        let items = try XCTUnwrap(components.queryItems)
        let page = items.first(where: { $0.name == "page" })?.value
        let perPage = items.first(where: { $0.name == "per_page" })?.value
        XCTAssertEqual(page, "2")
        XCTAssertEqual(perPage, "10")
    }

    // Privacy: Comment type structurally cannot carry anonymous_id.
    // A payload without that field must decode successfully (and the property
    // simply does not exist on the model — it cannot be decoded into anything).
    func testCommentDecodesSuccessfullyWithoutAnonymousIDField() throws {
        let data = Data(F2Fixtures.commentWithoutAnonymousIDJSON.utf8)
        // The SDK's own decoder: the fixture's fractional-second timestamp
        // ("…09:00:00.000Z") is rejected by Foundation's built-in `.iso8601`
        // strategy on some OS versions (it failed on the macos-15 CI runner).
        let decoder = FeedzzieAPIClient.makeDecoder()
        let comment = try decoder.decode(Comment.self, from: data)

        XCTAssertEqual(comment.id, "comment-priv")
        XCTAssertEqual(comment.content, "No anon id here")
        // Confirm the model has no anonymous_id property at the type level: if it
        // did, this line would not compile (there is no such stored property).
        // The assertion here is that the decode above did not throw — meaning the
        // type is agnostic to extra keys (default JSON decoding ignores unknowns).
        XCTAssertNil(comment.authorName)
    }

    // Swift structural test: Comment.self must NOT have an anonymousId property.
    // This is a compile-time guard expressed as a runtime mirror walk.
    func testCommentTypeHasNoAnonymousIDProperty() {
        let mirror = Mirror(reflecting: Comment(
            id: "x",
            content: "y",
            createdAt: Date()
        ))
        let propertyNames = mirror.children.compactMap { $0.label }
        XCTAssertFalse(
            propertyNames.contains("anonymousId"),
            "Comment must not expose an anonymousId property (privacy contract)"
        )
        XCTAssertFalse(
            propertyNames.contains("anonymous_id"),
            "Comment must not expose an anonymous_id property (privacy contract)"
        )
    }
}

// MARK: - Item 3: Post comment

final class PostCommentTests: XCTestCase {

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

    // 3a: pending: false — returns the comment, pending is false
    func testPostCommentNotPendingReturnsComment() async throws {
        state.enqueue(.json(statusCode: 201, string: F2Fixtures.postCommentNotPendingJSON))
        let client = makeClient(state: state)
        let posted = try await client.postComment(
            ideaId: "idea-abc",
            content: "My first comment",
            anonymousId: "anon-1"
        )

        XCTAssertEqual(posted.comment.id, "comment-new")
        XCTAssertEqual(posted.comment.content, "My first comment")
        XCTAssertFalse(posted.pending)
    }

    // 3b: pending: true — pending flag is set
    func testPostCommentPendingReturnsPendingTrue() async throws {
        state.enqueue(.json(statusCode: 201, string: F2Fixtures.postCommentPendingJSON))
        let client = makeClient(state: state)
        let posted = try await client.postComment(
            ideaId: "idea-abc",
            content: "Awaiting review",
            anonymousId: "anon-1"
        )

        XCTAssertTrue(posted.pending)
        XCTAssertEqual(posted.comment.id, "comment-pending")
    }

    // Outgoing body must contain anonymous_id and content
    func testPostCommentBodyContainsAnonymousIDAndContent() async throws {
        state.enqueue(.json(statusCode: 201, string: F2Fixtures.postCommentNotPendingJSON))
        let client = makeClient(state: state)
        _ = try await client.postComment(
            ideaId: "idea-abc",
            content: "My first comment",
            anonymousId: "anon-xyz"
        )

        let req = try XCTUnwrap(state.capturedRequests.first)
        let bodyData = try XCTUnwrap(req.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])

        XCTAssertEqual(body["anonymous_id"] as? String, "anon-xyz")
        XCTAssertEqual(body["content"] as? String, "My first comment")
    }

    // Outgoing body must NOT contain parent_id when none is passed
    func testPostCommentBodyOmitsParentIDWhenNil() async throws {
        state.enqueue(.json(statusCode: 201, string: F2Fixtures.postCommentNotPendingJSON))
        let client = makeClient(state: state)
        _ = try await client.postComment(
            ideaId: "idea-abc",
            content: "Top-level comment",
            parentId: nil,
            anonymousId: "anon-xyz"
        )

        let req = try XCTUnwrap(state.capturedRequests.first)
        let bodyData = try XCTUnwrap(req.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])

        // parent_id key must be completely absent (not null) when not provided
        XCTAssertFalse(
            body.keys.contains("parent_id"),
            "parent_id must be omitted from the body when no parent is provided"
        )
    }

    // Outgoing body must include parent_id when a parent is passed
    func testPostCommentBodyIncludesParentIDWhenProvided() async throws {
        state.enqueue(.json(statusCode: 201, string: F2Fixtures.postCommentNotPendingJSON))
        let client = makeClient(state: state)
        _ = try await client.postComment(
            ideaId: "idea-abc",
            content: "Reply to comment-1",
            parentId: "comment-1",
            anonymousId: "anon-xyz"
        )

        let req = try XCTUnwrap(state.capturedRequests.first)
        let bodyData = try XCTUnwrap(req.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])

        XCTAssertEqual(body["parent_id"] as? String, "comment-1")
    }

    func testPostCommentHitsCorrectPath() async throws {
        state.enqueue(.json(statusCode: 201, string: F2Fixtures.postCommentNotPendingJSON))
        let client = makeClient(state: state)
        _ = try await client.postComment(
            ideaId: "idea-abc",
            content: "Hello",
            anonymousId: "anon-1"
        )

        let req = try XCTUnwrap(state.capturedRequests.first)
        XCTAssertEqual(req.url?.path, "/api/widget/ideas/idea-abc/comments")
        XCTAssertEqual(req.httpMethod, "POST")
    }
}

// MARK: - Item 4: identify — sparse body + idempotent + WidgetUser decode

final class IdentifyTests: XCTestCase {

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

    // Outgoing body must use snake_case keys
    func testIdentifyBodyUsesSnakeCaseKeys() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.identifyUserJSON))
        let client = makeClient(state: state)
        _ = try await client.identify(
            anonymousId: "anon-test-123",
            email: "ada@example.com",
            name: "Ada Lovelace",
            customId: "cust-001",
            paymentPerMonth: 9.99
        )

        let req = try XCTUnwrap(state.capturedRequests.first)
        let bodyData = try XCTUnwrap(req.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])

        XCTAssertNotNil(body["anonymous_id"], "Must use snake_case key 'anonymous_id'")
        XCTAssertNotNil(body["email"], "Must use 'email'")
        XCTAssertNotNil(body["name"], "Must use 'name'")
        XCTAssertNotNil(body["custom_id"], "Must use snake_case key 'custom_id'")
        XCTAssertNotNil(body["payment_per_month"], "Must use snake_case key 'payment_per_month'")

        // Confirm camelCase variants are absent
        XCTAssertNil(body["anonymousId"], "'anonymousId' (camelCase) must NOT appear")
        XCTAssertNil(body["customId"], "'customId' (camelCase) must NOT appear")
        XCTAssertNil(body["paymentPerMonth"], "'paymentPerMonth' (camelCase) must NOT appear")
    }

    // Sparse: calling with only email must NOT send custom_id, payment_per_month, or name
    func testIdentifyWithEmailOnlyOmitsOtherKeys() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.identifyUserEmailOnlyJSON))
        let client = makeClient(state: state)
        _ = try await client.identify(anonymousId: "anon-test-456", email: "grace@example.com")

        let req = try XCTUnwrap(state.capturedRequests.first)
        let bodyData = try XCTUnwrap(req.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])

        // anonymous_id is always present
        XCTAssertEqual(body["anonymous_id"] as? String, "anon-test-456")
        XCTAssertEqual(body["email"] as? String, "grace@example.com")

        // These keys must be completely absent (not null) for a true sparse merge
        XCTAssertFalse(body.keys.contains("name"),
            "name must be absent when nil is passed")
        XCTAssertFalse(body.keys.contains("custom_id"),
            "custom_id must be absent when nil is passed")
        XCTAssertFalse(body.keys.contains("payment_per_month"),
            "payment_per_month must be absent when nil is passed")
    }

    // Sparse: calling with only payment_per_month must not send email/name/custom_id
    func testIdentifyWithPaymentOnlyOmitsIdentityKeys() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.identifyUserEmailOnlyJSON))
        let client = makeClient(state: state)
        _ = try await client.identify(anonymousId: "anon-test-456", paymentPerMonth: 9.99)

        let req = try XCTUnwrap(state.capturedRequests.first)
        let bodyData = try XCTUnwrap(req.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])

        XCTAssertEqual(body["payment_per_month"] as? Double, 9.99)
        XCTAssertFalse(body.keys.contains("email"))
        XCTAssertFalse(body.keys.contains("name"))
        XCTAssertFalse(body.keys.contains("custom_id"))
    }

    // Idempotent wire behaviour: two calls with different fields each only send
    // their own provided keys (not keys from a prior call).
    func testTwoSequentialCallsEachSendOnlyTheirOwnKeys() async throws {
        state.enqueueAll([
            .json(statusCode: 200, string: F2Fixtures.identifyUserEmailOnlyJSON),
            .json(statusCode: 200, string: F2Fixtures.identifyUserJSON),
        ])
        let client = makeClient(state: state)

        // First call: email only
        _ = try await client.identify(anonymousId: "anon-456", email: "grace@example.com")
        // Second call: name + custom_id only
        _ = try await client.identify(anonymousId: "anon-456", name: "Grace Hopper", customId: "c002")

        XCTAssertEqual(state.capturedRequests.count, 2)

        // First request: has email, no name/custom_id/payment
        let firstBody = try XCTUnwrap(
            JSONSerialization.jsonObject(with: XCTUnwrap(state.capturedRequests[0].httpBody)) as? [String: Any]
        )
        XCTAssertNotNil(firstBody["email"])
        XCTAssertFalse(firstBody.keys.contains("name"))
        XCTAssertFalse(firstBody.keys.contains("custom_id"))

        // Second request: has name + custom_id, no email/payment
        let secondBody = try XCTUnwrap(
            JSONSerialization.jsonObject(with: XCTUnwrap(state.capturedRequests[1].httpBody)) as? [String: Any]
        )
        XCTAssertNotNil(secondBody["name"])
        XCTAssertNotNil(secondBody["custom_id"])
        XCTAssertFalse(secondBody.keys.contains("email"))
        XCTAssertFalse(secondBody.keys.contains("payment_per_month"))
    }

    // WidgetUser decode — all fields including payment_per_month → paymentPerMonth
    func testIdentifyDecodesWidgetUserResponse() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.identifyUserJSON))
        let client = makeClient(state: state)
        let user = try await client.identify(
            anonymousId: "anon-test-123",
            email: "ada@example.com",
            name: "Ada Lovelace",
            customId: "cust-001",
            paymentPerMonth: 9.99
        )

        XCTAssertEqual(user.id, "user-uuid-1")
        XCTAssertEqual(user.anonymousId, "anon-test-123")
        XCTAssertEqual(user.email, "ada@example.com")
        XCTAssertEqual(user.name, "Ada Lovelace")
        XCTAssertEqual(user.customId, "cust-001")
        XCTAssertEqual(user.paymentPerMonth, 9.99,
            "payment_per_month must decode to the paymentPerMonth property")
    }

    // WidgetUser with null optional fields
    func testIdentifyDecodesWidgetUserWithNullOptionals() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.identifyUserEmailOnlyJSON))
        let client = makeClient(state: state)
        let user = try await client.identify(anonymousId: "anon-test-456", email: "grace@example.com")

        XCTAssertEqual(user.email, "grace@example.com")
        XCTAssertNil(user.name)
        XCTAssertNil(user.customId)
        XCTAssertNil(user.paymentPerMonth)
    }

    func testIdentifyHitsCorrectPath() async throws {
        state.enqueue(.json(statusCode: 200, string: F2Fixtures.identifyUserJSON))
        let client = makeClient(state: state)
        _ = try await client.identify(anonymousId: "anon-test-123")

        let req = try XCTUnwrap(state.capturedRequests.first)
        XCTAssertEqual(req.url?.path, "/api/widget/users/identify")
        XCTAssertEqual(req.httpMethod, "POST")
    }
}

// MARK: - Item 5: Feedzzie.updateUser(payment:) uses the persisted anonymous id

@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
final class UpdateUserTests: XCTestCase {

    private var state: MockURLProtocolState!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
    }

    override func tearDown() {
        state.unregister()
        state = nil
        // Always reset the global runtime so tests cannot bleed state.
        MainActor.assumeIsolated { Feedzzie.reset() }
        super.tearDown()
    }

    func testUpdateUserSendsPaymentPerMonthForPersistedAnonymousID() async throws {
        // Inject a mock runtime so we control the anonymous id without the Keychain.
        let client = makeClient(state: state)
        let knownAnonID = "anon-known-id"
        let suiteName = temporarySuiteName()

        // Wire the global runtime with our mock client + known id.
        await MainActor.run {
            Feedzzie.runtime = Feedzzie.Runtime(
                apiKey: "fz_pub_testkey",
                baseURL: URL(string: "https://feedzzie.test")!,
                client: client,
                identity: AnonymousIdentity(
                    service: "com.feedzzie.test.\(UUID().uuidString)",
                    account: "test-anon"
                ),
                store: SubscriptionStore(defaults: UserDefaults(suiteName: suiteName)!)
            )
        }

        // Enqueue a response for the identify call updateUser fires.
        let responseJSON = """
        {
          "user": {
            "id": "user-1",
            "anonymous_id": "\(knownAnonID)",
            "email": null,
            "name": null,
            "custom_id": null,
            "payment_per_month": 9.99
          }
        }
        """
        state.enqueue(.json(statusCode: 200, string: responseJSON))

        // updateUser is fire-and-forget; give the detached Task time to run.
        await MainActor.run { Feedzzie.updateUser(payment: .monthly(9.99)) }
        // Allow the Task to complete.
        try await Task.sleep(nanoseconds: 200_000_000)

        // Exactly one identify request must have been sent.
        XCTAssertEqual(state.requestCount, 1, "updateUser must fire exactly one identify request")

        let req = try XCTUnwrap(state.capturedRequests.first)
        let bodyData = try XCTUnwrap(req.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])

        // payment_per_month must be present with the correct value.
        XCTAssertEqual(body["payment_per_month"] as? Double, 9.99)
        // Sparse: only anonymous_id + payment_per_month; no email/name/custom_id.
        XCTAssertFalse(body.keys.contains("email"))
        XCTAssertFalse(body.keys.contains("name"))
        XCTAssertFalse(body.keys.contains("custom_id"))
        // anonymous_id is always present.
        XCTAssertNotNil(body["anonymous_id"])
    }
}
