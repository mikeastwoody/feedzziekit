import Combine
import SwiftUI
import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.1.4 (on by default since 0.3.0): with
/// ``FeedzzieConfig/requiresRulesAcceptance``, the
/// new-idea form shows the board's rules and keeps "Submit" disabled until the
/// user agrees to them. The agreement is kept, with the rules' version, only
/// once an idea is sent; a new version asks again. Turned off, nothing changes.
///
/// The rules say what the board does with a new idea, as its `/config` says
/// (`settings.require_approval`): reviewed before it is public, or public at
/// once. From a server without the field they promise the review, as in
/// 0.3.0; until `/config` answers, or when it fails, they say nothing of when
/// an idea is public, and an open form changes them when it answers. The
/// three texts share one version, so nobody who agreed is asked again.
@available(iOS 17, macOS 14, *)
final class BoardRulesTests: XCTestCase {

    private var state: MockURLProtocolState!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
        suiteName = temporarySuiteName()
    }

    override func tearDown() {
        state.unregister()
        state = nil
        suiteName = nil
        MainActor.assumeIsolated {
            Feedzzie.config = FeedzzieConfig()
            Feedzzie.theme = FeedzzieTheme()
            Feedzzie.reset()
        }
        super.tearDown()
    }

    private let createdIdeaJSON = #"""
    { "idea": { "id": "new-1", "title": "Great idea", "description": null, "status": "pending_review",
      "vote_count": 0, "comment_count": 0, "created_at": "2026-10-26T10:00:00.000Z", "topic": null } }
    """#

    private func makeClient() -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: 0
        )
    }

    @MainActor
    private func makeVM(moderation: BoardModerationStore) -> FeedbackListVM {
        FeedbackListVM(client: makeClient(), anonymousID: "anon-1", moderation: moderation)
    }

    /// The rules the new-idea form shows.
    @MainActor
    private func rulesShown() -> String {
        let store = BoardModerationStore(defaults: nil)
        return SubmitIdeaView(viewModel: makeVM(moderation: store), tint: .indigo, moderation: store).rulesText
    }

    /// The SDK's `/config` bootstrap, against a board whose settings carry
    /// `require_approval` as `requireApproval` (`nil` leaves the field out)
    /// and none of the others at its default, so the test can see them land.
    @MainActor
    private func loadConfig(requireApproval: Any?) async throws {
        try await startConfig(requireApproval: requireApproval).value
    }

    /// ``loadConfig(requireApproval:)`` started, not answered yet.
    @MainActor
    private func startConfig(requireApproval: Any?) throws -> Task<Void, Never> {
        var settings: [String: Any] = [
            "is_enabled": true,
            "primary_color": "#112233",
            "show_branding": false,
            "require_email": true,
            "branding": [String: Any](),
        ]
        settings["require_approval"] = requireApproval
        let config: [String: Any] = [
            "organization": ["name": "Acme", "slug": "acme"],
            "settings": settings,
        ]
        let body = try JSONSerialization.data(withJSONObject: config)
        state.enqueue(.json(statusCode: 200, string: String(decoding: body, as: UTF8.self)))
        return Feedzzie.bootstrapConfigForTesting(using: makeClient())
    }

    /// What `/config` set besides the rules, as 0.3.0 does: branding and color
    /// from the server, the email field and the rules switch left as the app had
    /// them.
    @MainActor
    private func assertTheRestOfConfigAsIn030(_ message: String, line: UInt = #line) {
        XCTAssertFalse(Feedzzie.config.showBranding, message, line: line)
        XCTAssertEqual(Feedzzie.theme.primaryColor, .init(hex: "#112233"), message, line: line)
        XCTAssertEqual(Feedzzie.config.emailField, FeedzzieConfig.EmailFieldRequirement.none, message, line: line)
        XCTAssertTrue(Feedzzie.config.requiresRulesAcceptance, message, line: line)
    }

    /// `key` in `language`, from the SDK's catalog.
    private func localized(_ key: String, _ language: String) throws -> String {
        let path = try XCTUnwrap(Bundle.module.path(forResource: language, ofType: "lproj"), language)
        let value = try XCTUnwrap(Bundle(path: path)).localizedString(forKey: key, value: nil, table: nil)
        XCTAssertNotEqual(value, key, "\(language) has no \(key)")
        return value
    }

    /// The rules of 0.3.0 in English, which a board with approval on keeps.
    private static let reviewedRules = "Zero tolerance for objectionable content and abusive users: "
        + "nothing offensive, abusive or illegal, and no personal information. We review every idea "
        + "before it's public, remove anything that breaks these rules and block whoever sent it."

    /// The English rules while the SDK cannot tell what the board does.
    private static let unknownApprovalRules = "Zero tolerance for objectionable content and abusive users: "
        + "nothing offensive, abusive or illegal, and no personal information. "
        + "We remove anything that breaks these rules and block whoever sent it."

    private static let languages = ["en", "es", "pt", "uk", "de", "cs", "fr", "nb", "pl", "sv", "it", "nl"]

    private static let rulesKeys = [
        "feedzzie.rules.body", "feedzzie.rules.body.noReview", "feedzzie.rules.body.unknownApproval",
    ]

    // MARK: - On by default

    @MainActor
    func testTheRulesAreOnByDefaultAndCanBeTurnedOff() {
        XCTAssertTrue(FeedzzieConfig().requiresRulesAcceptance)
        let store = BoardModerationStore(defaults: nil)
        let form = SubmitIdeaView(viewModel: makeVM(moderation: store), tint: .indigo, moderation: store)
        XCTAssertTrue(form.asksForRules)

        Feedzzie.config.requiresRulesAcceptance = false
        XCTAssertFalse(form.asksForRules)
    }

    /// Without the rules, "Submit" follows the same conditions as in 0.1.3.
    @MainActor
    func testWithoutTheRulesSubmitIsEnabledAsBefore() {
        func canSubmit(_ title: String, _ email: String = "", _ requirement: FeedzzieConfig.EmailFieldRequirement = .optional, submitting: Bool = false) -> Bool {
            SubmitIdeaView.canSubmit(title: title, email: email, emailRequirement: requirement, isSubmitting: submitting, asksForRules: false, acceptsRules: false)
        }
        XCTAssertTrue(canSubmit("Dark mode"))
        XCTAssertFalse(canSubmit("   "))
        XCTAssertFalse(canSubmit("Dark mode", "", .required))
        XCTAssertTrue(canSubmit("Dark mode", "a@b.com", .required))
        XCTAssertFalse(canSubmit("Dark mode", submitting: true))
    }

    // MARK: - Asking

    @MainActor
    func testTheFormAsksForTheRulesUntilTheyAreAgreedTo() {
        Feedzzie.config.requiresRulesAcceptance = true
        let store = BoardModerationStore(defaults: nil)
        let form = SubmitIdeaView(viewModel: makeVM(moderation: store), tint: .indigo, moderation: store)
        XCTAssertTrue(form.asksForRules)

        store.acceptRules()
        XCTAssertFalse(form.asksForRules, "agreed: the form shows only the rules")
    }

    /// "Submit" stays disabled until the switch is on, whatever else is filled in.
    @MainActor
    func testSubmitIsDisabledUntilTheRulesAreAgreedTo() {
        XCTAssertFalse(SubmitIdeaView.canSubmit(title: "Dark mode", email: "", emailRequirement: .none, isSubmitting: false, asksForRules: true, acceptsRules: false))
        XCTAssertTrue(SubmitIdeaView.canSubmit(title: "Dark mode", email: "", emailRequirement: .none, isSubmitting: false, asksForRules: true, acceptsRules: true))
        XCTAssertFalse(SubmitIdeaView.canSubmit(title: "", email: "", emailRequirement: .none, isSubmitting: false, asksForRules: true, acceptsRules: true), "the switch does not replace the title")
    }

    // MARK: - The version

    @MainActor
    func testAgreeingKeepsTheVersionAndANewVersionAsksAgain() {
        let store = BoardModerationStore(defaults: nil)
        XCTAssertNil(store.acceptedRulesVersion)
        XCTAssertTrue(store.needsRulesAcceptance(version: 1))

        store.acceptRules(version: 1)
        XCTAssertEqual(store.acceptedRulesVersion, 1)
        XCTAssertFalse(store.needsRulesAcceptance(version: 1))
        XCTAssertTrue(store.needsRulesAcceptance(version: 2), "new rules: asked again")
    }

    @MainActor
    func testTheAgreementIsKeptOnTheDevice() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        BoardModerationStore(defaults: defaults).acceptRules(version: 3)
        let reopened = BoardModerationStore(defaults: defaults)
        XCTAssertEqual(reopened.acceptedRulesVersion, 3)
        XCTAssertFalse(reopened.needsRulesAcceptance(version: 3))
        XCTAssertEqual(defaults.object(forKey: "com.feedzzie.sdk.acceptedRulesVersion") as? Int, 3, "in the SDK's own key")
    }

    // MARK: - Kept only once an idea is sent

    @MainActor
    func testAFailedSubmissionKeepsNoAgreement() async {
        let store = BoardModerationStore(defaults: nil)
        let vm = makeVM(moderation: store)
        state.enqueue(.json(statusCode: 400, string: #"{ "error": "Title is too long" }"#))

        let created = await vm.submitIdea(title: "Great idea", description: nil, email: nil, acceptingRulesVersion: 1)

        XCTAssertNil(created)
        XCTAssertNil(store.acceptedRulesVersion, "not sent: the form asks again")
        XCTAssertTrue(store.ownIdeaIDs.isEmpty)
    }

    @MainActor
    func testASentIdeaKeepsTheAgreementAndIsTheDevicesOwn() async {
        let store = BoardModerationStore(defaults: nil)
        let vm = makeVM(moderation: store)
        state.enqueue(.json(statusCode: 201, string: createdIdeaJSON))

        let created = await vm.submitIdea(title: "Great idea", description: nil, email: nil, acceptingRulesVersion: 1)

        XCTAssertEqual(created?.id, "new-1")
        XCTAssertEqual(store.acceptedRulesVersion, 1)
        XCTAssertEqual(store.ownIdeaIDs, ["new-1"])
    }

    /// The public `submitIdea` records the idea as the device's own but no
    /// agreement: only the form that asked for the rules records one.
    @MainActor
    func testSubmittingWithoutTheRulesKeepsNoAgreement() async {
        let store = BoardModerationStore(defaults: nil)
        let vm = makeVM(moderation: store)
        state.enqueue(.json(statusCode: 201, string: createdIdeaJSON))

        _ = await vm.submitIdea(title: "Great idea", description: nil, email: nil)

        XCTAssertNil(store.acceptedRulesVersion)
        XCTAssertEqual(store.ownIdeaIDs, ["new-1"])
    }

    // MARK: - The text

    /// The three rules come in every language the SDK ships, with no minimum
    /// age and no link: no digits and no URL.
    func testTheRulesHaveNoAgeAndNoLinkInAnyLanguage() throws {
        for language in Self.languages {
            for key in Self.rulesKeys {
                let rules = try localized(key, language)
                XCTAssertNil(rules.rangeOfCharacter(from: .decimalDigits), "\(language): \(rules)")
                XCTAssertFalse(rules.contains("://") || rules.contains("www."), "\(language): \(rules)")
            }
        }
    }

    /// The rules without the review ask the same of the user as those with it,
    /// word for word in every language (their first sentence), and are not
    /// the same text.
    func testBothRulesAskTheSameOfTheUserInEveryLanguage() throws {
        for language in Self.languages {
            let reviewed = try localized("feedzzie.rules.body", language)
            let atOnce = try localized("feedzzie.rules.body.noReview", language)
            XCTAssertNotEqual(atOnce, reviewed, language)
            let firstSentence = { (text: String) in text.components(separatedBy: ". ").first }
            XCTAssertEqual(firstSentence(atOnce), firstSentence(reviewed), language)
        }
        XCTAssertEqual(try localized("feedzzie.rules.body", "en"), Self.reviewedRules, "the rules of 0.3.0, unchanged")
        let atOnce = try localized("feedzzie.rules.body.noReview", "en")
        XCTAssertTrue(atOnce.contains("Your idea is public as soon as you send it."), atOnce)
        XCTAssertFalse(atOnce.localizedCaseInsensitiveContains("review"), atOnce)
    }

    /// The rules for a board the SDK cannot tell about are, in every language,
    /// those without the review with no sentence on when an idea is public:
    /// the first sentence of both, then the removal and blocking of the rules
    /// without the review.
    func testTheRulesForAnUnknownBoardSayNothingOfWhenAnIdeaIsPublicInEveryLanguage() throws {
        func sentences(_ text: String) -> [String] { text.components(separatedBy: ". ") }
        for language in Self.languages {
            let reviewed = sentences(try localized("feedzzie.rules.body", language))
            let atOnce = sentences(try localized("feedzzie.rules.body.noReview", language))
            let unknown = sentences(try localized("feedzzie.rules.body.unknownApproval", language))
            XCTAssertEqual(atOnce.count, 3, language)
            XCTAssertEqual(unknown, [reviewed[0], atOnce[2]], language)
        }
        let unknown = try localized("feedzzie.rules.body.unknownApproval", "en")
        XCTAssertEqual(unknown, Self.unknownApprovalRules)
        XCTAssertFalse(unknown.localizedCaseInsensitiveContains("review"), unknown)
        XCTAssertFalse(unknown.localizedCaseInsensitiveContains("public"), unknown)
    }

    // MARK: - The text says what the board does (`require_approval`)

    /// A board that holds each idea for approval: the rules promise the
    /// review, as in 0.3.0.
    @MainActor
    func testABoardThatHoldsIdeasForApprovalShowsTheRulesWithTheReview() async throws {
        try await loadConfig(requireApproval: true)

        XCTAssertEqual(BoardApproval.shared.setting, .answered(requireApproval: true))
        XCTAssertEqual(rulesShown(), FZStrings.string("feedzzie.rules.body"))
        assertTheRestOfConfigAsIn030("require_approval true")
    }

    /// A board that publishes each idea at once: the rules promise no review.
    @MainActor
    func testABoardThatPublishesIdeasAtOnceShowsTheRulesWithoutTheReview() async throws {
        try await loadConfig(requireApproval: false)

        XCTAssertEqual(BoardApproval.shared.setting, .answered(requireApproval: false))
        XCTAssertEqual(rulesShown(), FZStrings.string("feedzzie.rules.body.noReview"))
        XCTAssertNotEqual(rulesShown(), FZStrings.string("feedzzie.rules.body"))
        assertTheRestOfConfigAsIn030("require_approval false")
    }

    /// With nothing readable for `require_approval` (left out by a server that
    /// predates it, `null`, another type), the rules stay those of 0.3.0, the
    /// rest of `/config` still lands, and a board that said `false` before
    /// says nothing now.
    @MainActor
    func testWithoutTheFieldTheRulesStayThoseOf030() async throws {
        for value: Any? in [nil, NSNull(), "false"] {
            try await loadConfig(requireApproval: false)
            XCTAssertEqual(BoardApproval.shared.setting, .answered(requireApproval: false))
            Feedzzie.config = FeedzzieConfig()
            Feedzzie.theme = FeedzzieTheme()

            try await loadConfig(requireApproval: value)

            let name = String(describing: value)
            XCTAssertEqual(BoardApproval.shared.setting, .answered(requireApproval: nil), name)
            XCTAssertEqual(rulesShown(), FZStrings.string("feedzzie.rules.body"), name)
            assertTheRestOfConfigAsIn030(name)
        }
    }

    /// Before `/config` answers, also after a `configure` that follows one
    /// whose board said `false`, and when it fails, the rules say nothing of
    /// when an idea is public: neither the review nor publication at once.
    @MainActor
    func testBeforeConfigAnswersAndWhenItFailsTheRulesSayNothingOfWhenAnIdeaIsPublic() async throws {
        let unknown = FZStrings.string("feedzzie.rules.body.unknownApproval")
        XCTAssertNotEqual(unknown, FZStrings.string("feedzzie.rules.body"))
        XCTAssertNotEqual(unknown, FZStrings.string("feedzzie.rules.body.noReview"))

        Feedzzie.reset()
        XCTAssertEqual(BoardApproval.shared.setting, .unknown)
        XCTAssertEqual(rulesShown(), unknown, "never loaded")

        try await loadConfig(requireApproval: false)
        state.enqueue(.json(statusCode: 200, string: #"{ "settings": { "require_approval": false } }"#))
        let next = Feedzzie.bootstrapConfigForTesting(using: makeClient())
        XCTAssertEqual(BoardApproval.shared.setting, .unknown, "a new configure, not answered yet")
        XCTAssertEqual(rulesShown(), unknown, "a new configure, not answered yet")
        await next.value
        XCTAssertEqual(BoardApproval.shared.setting, .answered(requireApproval: false), "answered")

        state.enqueue(.json(statusCode: 500, string: #"{ "error": "Something went wrong" }"#))
        await Feedzzie.bootstrapConfigForTesting(using: makeClient()).value

        XCTAssertEqual(BoardApproval.shared.setting, .unknown, "failed")
        XCTAssertEqual(rulesShown(), unknown, "failed")
    }

    /// A form opened before `/config` answers is redrawn when it does, with
    /// nothing else on it changed, and its rules go from those for an unknown
    /// board to the board's own. A form that follows another board is not.
    ///
    /// The redraw is what `ImageRenderer` publishes when its content changes.
    /// On iOS it publishes nothing for content that holds a `NavigationStack`,
    /// the form's root, whatever changes, even a `Text` in one, so the redraw
    /// itself is proven on macOS only: on iOS the test checks the rules alone.
    @MainActor
    func testAnOpenFormChangesItsRulesWhenConfigAnswers() async throws {
        Feedzzie.reset()
        let store = BoardModerationStore(defaults: nil)
        let form = SubmitIdeaView(viewModel: makeVM(moderation: store), tint: .indigo, moderation: store)
        let other = SubmitIdeaView(viewModel: makeVM(moderation: store), tint: .indigo, moderation: store, board: BoardApproval())
        let renderer = ImageRenderer(content: form.frame(width: 390, height: 844))
        let otherRenderer = ImageRenderer(content: other.frame(width: 390, height: 844))
        _ = renderer.cgImage
        _ = otherRenderer.cgImage
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(form.rulesText, FZStrings.string("feedzzie.rules.body.unknownApproval"), "open, not answered yet")

        let answering = try startConfig(requireApproval: false)
        #if os(iOS)
        await answering.value
        #else
        var redraws = 0
        var otherRedraws = 0
        let subscriptions = [
            renderer.objectWillChange.sink { redraws += 1 },
            otherRenderer.objectWillChange.sink { otherRedraws += 1 },
        ]
        await answering.value
        for _ in 0..<50 where redraws == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(100))
        subscriptions.forEach { $0.cancel() }

        XCTAssertGreaterThan(redraws, 0, "the open form is redrawn when /config answers")
        XCTAssertEqual(otherRedraws, 0, "a form that follows another board")
        #endif
        XCTAssertEqual(form.rulesText, FZStrings.string("feedzzie.rules.body.noReview"), "answered")
        XCTAssertEqual(other.rulesText, FZStrings.string("feedzzie.rules.body.unknownApproval"), "another board")
    }

    /// Whoever agreed to the rules (with 0.3.0, which wrote version 1 in the
    /// SDK's suite) is not asked again, whatever the board says; whoever never
    /// agreed is asked, whatever it says.
    @MainActor
    func testNobodyWhoAgreedIsAskedAgainWhateverTheBoardDoes() throws {
        XCTAssertEqual(BoardModerationStore.rulesVersion, 1, "the version 0.3.0 recorded")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.set(1, forKey: "com.feedzzie.sdk.acceptedRulesVersion")
        let agreed = BoardModerationStore(defaults: defaults)
        let never = BoardModerationStore(defaults: nil)

        let settings: [BoardApproval.Setting] = [
            .answered(requireApproval: true), .answered(requireApproval: false),
            .answered(requireApproval: nil), .unknown,
        ]
        for value in settings {
            BoardApproval.shared.setting = value
            let asksAgreed = SubmitIdeaView(viewModel: makeVM(moderation: agreed), tint: .indigo, moderation: agreed).asksForRules
            let asksNever = SubmitIdeaView(viewModel: makeVM(moderation: never), tint: .indigo, moderation: never).asksForRules
            XCTAssertFalse(asksAgreed, String(describing: value))
            XCTAssertTrue(asksNever, String(describing: value))
        }
    }
}
