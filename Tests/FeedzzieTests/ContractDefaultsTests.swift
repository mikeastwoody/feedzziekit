import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.3.0: the defaults ask for the least, and a board that asks for
/// more than the app does is honest about it: `require_email` on and an SDK left
/// at `.none` is refused at submit, with the text kept, a readable error and a
/// log for the developer. `/config` never raises or lowers the email field
/// (`VoteSubmitVMTests`), and when it fails it hides nothing.
final class ContractDefaultsTests: XCTestCase {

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

    /// A board whose logs for the developer land in `logs`.
    @MainActor
    private func makeVM(logs: LogBox, moderation: BoardModerationStore? = nil) -> FeedbackListVM {
        FeedbackListVM(
            client: makeClient(),
            anonymousID: "anon-1",
            moderation: moderation,
            developerLog: { logs.messages.append($0) }
        )
    }

    @MainActor
    private final class LogBox {
        var messages: [String] = []
    }

    // MARK: - Defaults

    @MainActor
    func testTheDefaultsAskForTheLeast() {
        let config = FeedzzieConfig()
        XCTAssertEqual(config.commentSection, .hide)
        XCTAssertEqual(config.emailField, FeedzzieConfig.EmailFieldRequirement.none)
        XCTAssertTrue(config.requiresRulesAcceptance)
        XCTAssertEqual(config.closedLoop, .hide)
        XCTAssertFalse(config.autoSubscribeOnVote)
    }

    @MainActor
    func testTheOtherDefaultsStayAsTheyWere() {
        let config = FeedzzieConfig()
        XCTAssertTrue(config.allowUndoVote)
        XCTAssertEqual(config.statusBadge, .show)
        XCTAssertTrue(config.showBranding)
        XCTAssertNil(config.boardTitle)
        XCTAssertNil(config.supportEmail)
    }

    /// 0.4.0: "Updates on your ideas" shows unless the host turns it off.
    @MainActor
    func testTheUpdatesOnYourIdeasShowByDefault() {
        XCTAssertEqual(FeedzzieConfig().ideaUpdates, .show)
        XCTAssertEqual(FeedzzieConfig(ideaUpdates: .hide).ideaUpdates, .hide)
    }

    // MARK: - A board that requires an email

    /// `POST /ideas` refuses an idea with no email while `require_email` is on:
    /// a 400 whose `error` is "Email is required".
    private let refusal = MockResponse.json(statusCode: 400, string: #"{ "error": "Email is required" }"#)

    @MainActor
    func testARefusedIdeaSaysAnEmailIsRequiredAndLogsWhatToChange() async {
        let moderation = BoardModerationStore(defaults: nil)
        let logs = LogBox()
        let vm = makeVM(logs: logs, moderation: moderation)
        state.enqueue(refusal)

        let created = await vm.submitIdea(title: "Dark mode", description: "At night", email: nil, acceptingRulesVersion: 1)

        XCTAssertNil(created, "the form stays open with what the user wrote")
        XCTAssertEqual(vm.errorMessage, FZStrings.string("feedzzie.error.emailRequired"))
        XCTAssertNotEqual(vm.errorMessage, "Email is required", "in the user's language, not the server's English")
        XCTAssertTrue(moderation.needsRulesAcceptance(), "a refused idea records nothing")
        XCTAssertEqual(logs.messages.count, 1)
        XCTAssertTrue(logs.messages.first?.contains("Feedzzie.config.emailField = .required") == true, "\(logs.messages)")
    }

    /// With `.optional` the form has the field, and the same refusal asks for it.
    @MainActor
    func testAnOptionalEmailLeftEmptyIsRefusedTheSameWay() async {
        Feedzzie.config.emailField = .optional
        let logs = LogBox()
        let vm = makeVM(logs: logs)
        state.enqueue(refusal)

        let created = await vm.submitIdea(title: "Dark mode", description: nil, email: "  ")

        XCTAssertNil(created)
        XCTAssertEqual(vm.errorMessage, FZStrings.string("feedzzie.error.emailRequired"))
        XCTAssertEqual(logs.messages.count, 1)
    }

    @MainActor
    func testAnotherRefusalKeepsTheServersMessageAndLogsNothing() async {
        let logs = LogBox()
        let vm = makeVM(logs: logs)
        state.enqueue(.json(statusCode: 400, string: #"{ "error": "Title is too long" }"#))

        _ = await vm.submitIdea(title: "Dark mode", description: nil, email: nil)

        XCTAssertEqual(vm.errorMessage, "Title is too long")
        XCTAssertTrue(logs.messages.isEmpty)
    }

    /// An email was sent: the refusal speaks of that one, and only the user can
    /// fix it.
    @MainActor
    func testARefusedEmailThatWasSentKeepsTheServersMessage() async {
        Feedzzie.config.emailField = .optional
        let logs = LogBox()
        let vm = makeVM(logs: logs)
        state.enqueue(.json(statusCode: 400, string: #"{ "error": "Invalid email" }"#))

        _ = await vm.submitIdea(title: "Dark mode", description: nil, email: "not-an-email")

        XCTAssertEqual(vm.errorMessage, "Invalid email")
        XCTAssertTrue(logs.messages.isEmpty)
    }

    // MARK: - A failing `/config`

    @MainActor
    func testAFailingConfigHidesNothing() async {
        state.enqueue(.json(statusCode: 500, string: #"{ "error": "Down" }"#))
        await Feedzzie.bootstrapConfigForTesting(using: makeClient()).value

        XCTAssertEqual(state.requestCount, 1, "/config was asked")
        XCTAssertTrue(Feedzzie.config.showBranding)
        XCTAssertEqual(Feedzzie.config.statusBadge, .show)
        XCTAssertEqual(Feedzzie.theme.primaryColor, .feedzzieDefault)

        let vm = FeedbackListVM(client: makeClient(), anonymousID: "anon-1")
        state.enqueue(.json(statusCode: 200, string: """
        { "ideas": [{ "id": "idea-1", "title": "Dark mode", "description": null, "status": "open",
          "vote_count": 5, "comment_count": 0, "created_at": "2026-06-17T10:00:00.000Z", "topic": null }],
          "total": 1, "hasMore": false }
        """))
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": { "idea-1": false } }"#))

        await vm.loadInitial()

        XCTAssertEqual(vm.ideas.map(\.id), ["idea-1"])
        XCTAssertNil(vm.loadErrorMessage)
    }
}
