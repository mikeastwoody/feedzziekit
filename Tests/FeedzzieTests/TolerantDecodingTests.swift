import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.3.0: what the server adds or changes later never costs an app
/// already in people's hands its board. Every type decoded from a response was
/// audited: `/config` never fails on a field, a value the SDK does not know
/// keeps the idea it speaks of, and a list loses only what a row can do without.
/// What a row cannot be drawn without stays required.
final class TolerantDecodingTests: XCTestCase {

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
            Feedzzie.theme = FeedzzieTheme()
            Feedzzie.reset()
        }
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeClient() -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: 0
        )
    }

    private func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    /// `string` through the client's own decoder, as a response is read.
    private func decode<T: Decodable>(_ type: T.Type, _ string: String) throws -> T {
        try FeedzzieAPIClient.makeDecoder().decode(type, from: Data(string.utf8))
    }

    /// Every setting, none of them at its default, so a field that took a
    /// default shows.
    private static var settings: [String: Any] {
        [
            "is_enabled": false,
            "primary_color": "#112233",
            "position": "top-left",
            "button_text": "Ideas",
            "show_branding": false,
            "require_email": true,
            "allow_anonymous_votes": false,
            "allow_anonymous_submissions": false,
            "branding": "opaque",
        ]
    }

    /// ``settings`` with `key` at the value that leaves the SDK as it was.
    private func expected(defaulting key: String) -> WidgetConfig.Settings {
        WidgetConfig.Settings(
            isEnabled: key == "is_enabled",
            primaryColor: key == "primary_color" ? "#6366f1" : "#112233",
            position: key == "position" ? "bottom-right" : "top-left",
            buttonText: key == "button_text" ? "Feedback" : "Ideas",
            showBranding: key == "show_branding",
            requireEmail: key != "require_email",
            allowAnonymousVotes: key == "allow_anonymous_votes",
            allowAnonymousSubmissions: key == "allow_anonymous_submissions",
            branding: key == "branding" ? nil : "opaque"
        )
    }

    private func config(settings: [String: Any]) throws -> String {
        try json(["organization": ["name": "Acme", "slug": "acme"], "settings": settings])
    }

    private func readSettings(_ settings: [String: Any]) async throws -> WidgetConfig.Settings {
        state.enqueue(.json(statusCode: 200, string: try config(settings: settings)))
        return try await makeClient().config().settings
    }

    /// One idea of `GET /ideas`, with `changes` over a complete one.
    private func idea(_ changes: [String: Any?] = [:]) throws -> [String: Any] {
        var idea: [String: Any] = [
            "id": "idea-1", "title": "Dark mode", "description": NSNull(), "status": "open",
            "vote_count": 5, "comment_count": 2, "created_at": "2026-06-17T10:00:00.000Z",
            "topic": ["name": "UI", "color": "#6366f1"],
        ]
        for (key, value) in changes {
            idea[key] = value
        }
        return idea
    }

    private func ideasResponse(_ ideas: [[String: Any]], extra: [String: Any?] = [:]) throws -> IdeasResponse {
        var body: [String: Any] = [
            "ideas": ideas, "total": ideas.count, "hasMore": false,
            "pagination": ["page": 1, "per_page": 20, "total": ideas.count, "total_pages": 1, "has_more": false] as [String: Any],
        ]
        for (key, value) in extra {
            body[key] = value
        }
        return try decode(IdeasResponse.self, try json(body))
    }

    // MARK: - `/config`

    func testKnownSettingsDecodeAsSent() async throws {
        let settings = try await readSettings(Self.settings)
        XCTAssertEqual(settings, WidgetConfig.Settings(
            isEnabled: false,
            primaryColor: "#112233",
            position: "top-left",
            buttonText: "Ideas",
            showBranding: false,
            requireEmail: true,
            allowAnonymousVotes: false,
            allowAnonymousSubmissions: false,
            branding: "opaque"
        ))
    }

    func testEachSettingMissingInTurnTakesItsDefault() async throws {
        for key in Self.settings.keys.sorted() {
            var settings = Self.settings
            settings[key] = nil
            let decoded = try await readSettings(settings)
            XCTAssertEqual(decoded, expected(defaulting: key), key)
        }
    }

    func testEachSettingSentAsNullTakesItsDefault() async throws {
        for key in Self.settings.keys.sorted() {
            var settings = Self.settings
            settings[key] = NSNull()
            let decoded = try await readSettings(settings)
            XCTAssertEqual(decoded, expected(defaulting: key), key)
        }
    }

    func testEachSettingOfAnotherTypeTakesItsDefault() async throws {
        for key in Self.settings.keys.sorted() {
            var settings = Self.settings
            settings[key] = ["a": "shape this SDK does not know"]
            let decoded = try await readSettings(settings)
            XCTAssertEqual(decoded, expected(defaulting: key), key)
        }
    }

    func testAResponseWithoutSettingsOrOrganizationStillDecodes() async throws {
        state.enqueue(.json(statusCode: 200, string: "{}"))
        let empty = try await makeClient().config()
        XCTAssertEqual(empty.settings, .whenTheServerSaysNothing)
        XCTAssertEqual(empty.organization, WidgetConfig.Organization(name: "", slug: ""))

        state.enqueue(.json(statusCode: 200, string: try json(["settings": Self.settings])))
        let noOrganization = try await makeClient().config()
        XCTAssertFalse(noOrganization.settings.showBranding, "the settings it did send still count")
    }

    /// The server sends `branding` as a JSON object, `{}` by default, which
    /// 0.2.4 declared as a string: `/config` failed on every real board, and
    /// none of its settings reached the SDK.
    @MainActor
    func testTheServersBrandingObjectLeavesTheSettingsThatComeWithIt() async throws {
        let brandings: [[String: Any]] = [[:], ["accent_color": "#123456", "font_family": "inter"]]
        for branding in brandings {
            var settings = Self.settings
            settings["branding"] = branding
            state.enqueue(.json(statusCode: 200, string: try config(settings: settings)))
            Feedzzie.config = FeedzzieConfig()

            await Feedzzie.bootstrapConfigForTesting(using: makeClient()).value

            XCTAssertFalse(Feedzzie.config.showBranding, "\(branding) reached the SDK")
            XCTAssertEqual(Feedzzie.theme.primaryColor, .init(hex: "#112233"))
            Feedzzie.theme = FeedzzieTheme()
        }
    }

    /// `require_approval` reads as sent; left out, `null` or another type, it
    /// reads as unknown (`nil`), never as either value, and costs no other
    /// setting.
    func testRequireApprovalReadsAsSentOrAsUnknown() async throws {
        let cases: [(Any?, Bool?)] = [(true, true), (false, false), (nil, nil), (NSNull(), nil), ("true", nil), (["on": true], nil)]
        for (sent, read) in cases {
            var settings = Self.settings
            settings["require_approval"] = sent
            let decoded = try await readSettings(settings)
            XCTAssertEqual(decoded.requireApproval, read, String(describing: sent))
            XCTAssertEqual(decoded.primaryColor, "#112233", String(describing: sent))
            XCTAssertFalse(decoded.showBranding, String(describing: sent))
        }
    }

    /// With every setting missing, the SDK stays as it was: its own accent and
    /// its branding, and what the integrator set.
    @MainActor
    func testAConfigWithNoSettingsLeavesTheSDKAsItWas() async throws {
        state.enqueue(.json(statusCode: 200, string: "{}"))
        await Feedzzie.bootstrapConfigForTesting(using: makeClient()).value
        XCTAssertEqual(Feedzzie.theme.primaryColor, .feedzzieDefault)
        XCTAssertTrue(Feedzzie.config.showBranding)

        let accent = FeedzzieTheme.ColorPair(hex: "#ff0000")
        Feedzzie.theme.primaryColor = accent
        Feedzzie.config.showBranding = false
        state.enqueue(.json(statusCode: 200, string: "{}"))
        await Feedzzie.bootstrapConfigForTesting(using: makeClient()).value
        XCTAssertEqual(Feedzzie.theme.primaryColor, accent)
        XCTAssertFalse(Feedzzie.config.showBranding)
    }

    /// A value other than the default, passed to `init`, is the integrator's:
    /// `/config` never replaces it, whether the server sends the field, leaves
    /// it out or sends no settings at all.
    @MainActor
    func testAValuePassedToAnInitWinsOverWhateverTheServerSays() async throws {
        let accent = FeedzzieTheme.ColorPair(hex: "#ff0000")
        var other = Self.settings
        other["show_branding"] = true
        var silent = Self.settings
        silent["show_branding"] = nil
        silent["primary_color"] = nil
        for body in [try config(settings: other), try config(settings: silent), "{}"] {
            Feedzzie.config = FeedzzieConfig(showBranding: false)
            Feedzzie.theme = FeedzzieTheme(primaryColor: accent)
            state.enqueue(.json(statusCode: 200, string: body))

            await Feedzzie.bootstrapConfigForTesting(using: makeClient()).value

            XCTAssertFalse(Feedzzie.config.showBranding, body)
            XCTAssertEqual(Feedzzie.theme.primaryColor, accent, body)
        }
    }

    /// The default value, passed to `init`, counts as not set: a `/config` that
    /// resolves later sets it, for a color equal to the default however it was
    /// built.
    @MainActor
    func testTheDefaultValuePassedToAnInitLetsTheServerSetIt() async throws {
        Feedzzie.config = FeedzzieConfig(showBranding: true)
        Feedzzie.theme = FeedzzieTheme(primaryColor: .init(hex: "#6366f1"))
        state.enqueue(.json(statusCode: 200, string: try config(settings: Self.settings)))

        await Feedzzie.bootstrapConfigForTesting(using: makeClient()).value

        XCTAssertFalse(Feedzzie.config.showBranding)
        XCTAssertEqual(Feedzzie.theme.primaryColor, .init(hex: "#112233"))
    }

    // MARK: - The review of an idea

    func testKnownReviewStatusesDecodeAsSent() throws {
        XCTAssertEqual(try decode(IdeaReviewStatus.self, #""approved""#), .approved)
        XCTAssertEqual(try decode(IdeaReviewStatus.self, #""pending""#), .pending)
        XCTAssertEqual(try decode(IdeaReviewStatus.self, #""gone""#), .gone)
    }

    func testAnUnknownReviewStatusDoesNotThrowOrReadAsGone() throws {
        XCTAssertEqual(try decode(IdeaReviewStatus.self, #""needs_changes""#), .pending)
        XCTAssertEqual(try decode(IdeaReviewStatus.self, "null"), .pending)
        XCTAssertEqual(try decode(IdeaReviewStatus.self, "7"), .pending)
    }

    func testAnEntryWithAnUnknownStatusDoesNotCostTheOthers() async throws {
        state.enqueue(.json(statusCode: 200, string: """
        { "ideas": [
          { "id": "a", "status": "approved" }, { "id": "b", "status": "needs_changes" },
          { "id": "c", "status": "gone" }, { "id": "d" }
        ], "next_check_in": 60 }
        """))
        let statuses = try await makeClient().reviewStatus(ideaIds: ["a", "b", "c", "d"])
        XCTAssertEqual(statuses, ["a": .approved, "b": .pending, "c": .gone, "d": .pending])
    }

    // MARK: - Ideas

    func testAnIdeaWithItsCountsLeftOutOrNullReadsZero() throws {
        let left = try ideasResponse([try idea(["vote_count": nil, "comment_count": nil])])
        XCTAssertEqual(left.ideas.first?.voteCount, 0)
        XCTAssertEqual(left.ideas.first?.commentCount, 0)

        let null = try ideasResponse([try idea(["vote_count": NSNull(), "comment_count": NSNull()])])
        XCTAssertEqual(null.ideas.first?.voteCount, 0)
        XCTAssertEqual(null.ideas.first?.commentCount, 0)
    }

    /// `topics.color` is nullable on the server.
    func testATopicWithoutAColorKeepsItsName() throws {
        let colorless: [String: Any] = ["name": "UI", "color": NSNull()]
        let topic = try ideasResponse([try idea(["topic": colorless])]).ideas.first?.topic
        XCTAssertEqual(topic, Topic(name: "UI", color: "#6366f1"))
    }

    func testATopicThatCannotBeReadDoesNotCostTheIdea() throws {
        let response = try ideasResponse([try idea(["topic": ["label": "UI"]])])
        XCTAssertEqual(response.ideas.map(\.id), ["idea-1"])
        XCTAssertNil(response.ideas.first?.topic)
    }

    func testCountsThatCannotBeReadLeaveTheTabsWithoutNumbers() throws {
        let response = try ideasResponse([try idea()], extra: ["counts": ["open": 3]])
        XCTAssertEqual(response.ideas.count, 1)
        XCTAssertNil(response.counts)
    }

    func testPaginationThatCannotBeReadFallsBackOnTheTopLevel() throws {
        let response = try ideasResponse([try idea()], extra: ["pagination": ["page": 1], "hasMore": true])
        XCTAssertNil(response.pagination)
        XCTAssertTrue(response.hasMore)
    }

    func testTotalAndHasMoreFallBackOnPaginationThenOnTheIdeas() throws {
        let fromPagination = try ideasResponse([try idea()], extra: [
            "total": nil, "hasMore": nil,
            "pagination": ["page": 1, "per_page": 1, "total": 9, "total_pages": 9, "has_more": true] as [String: Any],
        ])
        XCTAssertEqual(fromPagination.total, 9)
        XCTAssertTrue(fromPagination.hasMore)

        let alone = try ideasResponse([try idea()], extra: ["total": nil, "hasMore": nil, "pagination": nil])
        XCTAssertEqual(alone.total, 1)
        XCTAssertFalse(alone.hasMore)
    }

    /// An idea without one of them does not read; a list of ideas leaves it
    /// out and keeps the others (``MalformedIdeaTests``).
    func testWhatARowCannotBeDrawnWithoutStaysRequired() throws {
        for key in ["id", "title", "status", "created_at"] {
            let broken = try JSONSerialization.data(withJSONObject: try idea([key: nil]))
            XCTAssertThrowsError(try FeedzzieAPIClient.makeDecoder().decode(Idea.self, from: broken), key)
            let others = try idea(["id": "idea-2"])
            XCTAssertEqual(try ideasResponse([try idea([key: nil]), others]).ideas.map(\.id), ["idea-2"], key)
        }
    }

    func testUnknownFieldsAreIgnoredEverywhere() throws {
        let response = try ideasResponse(
            [try idea(["reactions": ["👍": 3], "topic": ["name": "UI", "color": "#6366f1", "icon": "star"]])],
            extra: ["cursor": "abc", "counts": ["all": 1, "open": 1, "needs_triage": 4]]
        )
        XCTAssertEqual(response.ideas.first?.voteCount, 5)
        XCTAssertEqual(response.counts?.all, 1)
        XCTAssertEqual(response.counts?.count(for: .unknown("needs_triage")), 4)
    }

    // MARK: - Comments

    func testACommentWithoutItsTeamFlagIsNotTheTeams() throws {
        let response = try decode(CommentsResponse.self, """
        { "comments": [{ "id": "c1", "content": "Nice", "created_at": "2026-06-17T10:00:00.000Z" }],
          "pagination": { "page": 1 } }
        """)
        XCTAssertEqual(response.comments.first?.isAdmin, false)
        XCTAssertNil(response.pagination, "pagination that cannot be read is none")
    }

    func testAPostedCommentWithoutItsPendingFlagIsNotLost() async throws {
        state.enqueue(.json(statusCode: 201, string: """
        { "comment": { "id": "c1", "content": "Nice", "created_at": "2026-06-17T10:00:00.000Z" } }
        """))
        let posted = try await makeClient().postComment(ideaId: "idea-1", content: "Nice", anonymousId: "anon-1")
        XCTAssertEqual(posted.comment.id, "c1")
        XCTAssertFalse(posted.pending)
    }

    // MARK: - Votes

    /// A 2xx means the server saved the vote: what it says of it never undoes
    /// the vote on the board.
    @MainActor
    func testAVoteTheServerSavedIsNotRolledBackWhateverItAnswers() async throws {
        for body in [#"{ "success": true }"#, #"{ "vote": { "created_at": "yesterday" } }"#] {
            let vm = FeedbackListVM(client: makeClient(), anonymousID: "anon-1")
            let idea = Idea(id: "idea-1", title: "Dark mode", status: .open, voteCount: 5, commentCount: 0, createdAt: .now)
            vm.showOnly(idea)
            state.enqueue(.json(statusCode: 201, string: body))

            await vm.toggleVote(idea)

            XCTAssertTrue(vm.hasVoted(idea), body)
            XCTAssertEqual(vm.voteCount(of: idea), 6, body)
            XCTAssertNil(vm.errorMessage, body)
        }
    }

    // MARK: - The board opens

    /// A server newer than this SDK: most settings left out, unknown fields and
    /// values, nullable columns at `null`, counts of another shape. Its settings
    /// reach the SDK, the board opens, and an idea in a review status the SDK
    /// does not know stays "In review".
    @MainActor
    func testTheBoardOpensOnAServerNewerThanTheSDK() async throws {
        state.enqueue(.json(statusCode: 200, string: """
        { "settings": { "show_branding": false, "branding": {}, "theme_schema": 2 }, "roadmap": {} }
        """))
        await Feedzzie.bootstrapConfigForTesting(using: makeClient()).value
        XCTAssertFalse(Feedzzie.config.showBranding, "/config reached the SDK")

        let pending = PendingIdeaStore(defaults: nil)
        pending.add(Idea(id: "mine", title: "Widgets", status: .open, voteCount: 0, commentCount: 0, createdAt: .now))
        let vm = FeedbackListVM(client: makeClient(), anonymousID: "anon-1", pendingIdeas: pending)
        let colorless: [String: Any] = ["name": "UI", "color": NSNull()]
        let newer = try idea([
            "status": "in_beta", "vote_count": NSNull(), "reactions": ["👍": 3], "topic": colorless,
        ])
        state.enqueue(.json(statusCode: 200, string: try json([
            "ideas": [newer], "total": 1, "hasMore": false, "cursor": "abc", "counts": ["open": 1],
        ])))
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-1": false } }"#))
        state.enqueue(.json(statusCode: 200, string: #"{ "ideas": [{ "id": "mine", "status": "needs_changes" }] }"#))

        await vm.loadInitial()

        XCTAssertEqual(vm.ideas.map(\.id), ["idea-1"])
        XCTAssertEqual(vm.ideas.first?.status, .unknown("in_beta"))
        XCTAssertEqual(vm.pendingIdeas.map(\.id), ["mine"])
        XCTAssertNil(vm.loadErrorMessage)
        XCTAssertNil(vm.errorMessage)
    }
}
