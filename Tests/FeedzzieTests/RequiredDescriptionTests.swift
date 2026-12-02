import XCTest
@testable import Feedzzie

/// A board with `require_description` on (`GET /api/widget/config`) refuses
/// with a 400 an idea whose description is missing or shorter than 20
/// characters, counted as the server counts them: Unicode code points of the
/// trimmed text (`Array.from(text.trim()).length`). The new-idea form marks the
/// description as required, counts it and keeps "Submit" disabled until it is
/// long enough, and the board's view model checks it before sending. Every
/// refusal of a new idea, the server's 400 about the description and its 429
/// (the daily limit of ideas per person, or the hourly limit per network),
/// says in the user's language what happened, never the server's English nor
/// "Rate limit reached. Try again in 86000s.".
final class RequiredDescriptionTests: XCTestCase {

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
            bundleId: nil,
            session: URLSession(configuration: state.makeConfiguration()),
            pause: { _ in }
        )
    }

    @MainActor
    private func makeVM(requiresDescription: Bool) -> FeedbackListVM {
        FeedbackListVM(
            client: makeClient(),
            anonymousID: "anon-1",
            descriptionRequirement: BoardDescriptionRequirement(isRequired: requiresDescription)
        )
    }

    private var createdIdea: MockResponse {
        .json(statusCode: 201, string: #"""
        { "idea": { "id": "new-1", "title": "Dark mode", "description": null, "status": "open",
          "vote_count": 0, "comment_count": 0, "created_at": "2026-11-14T10:00:00.000Z", "topic": null },
          "pending": false }
        """#)
    }

    private var postedIdeas: [URLRequest] {
        state.capturedRequests.filter { $0.httpMethod == "POST" && $0.url?.path == "/api/widget/ideas" }
    }

    private func settings(_ json: String) throws -> WidgetConfig.Settings {
        let body = #"{ "organization": { "name": "Acme", "slug": "acme" }, "settings": \#(json) }"#
        return try FeedzzieAPIClient.makeDecoder().decode(WidgetConfig.self, from: Data(body.utf8)).settings
    }

    private func english(_ key: String) throws -> String {
        let path = try XCTUnwrap(Bundle.module.path(forResource: "en", ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path)).localizedString(forKey: key, value: nil, table: nil)
    }

    /// Texts with their length as the server counts it, from
    /// `Array.from(text.trim()).length` in Node
    /// (`node -e 'console.log(Array.from(text.trim()).length)'`).
    private static let serverLengths: [(name: String, text: String, length: Int)] = [
        ("empty", "", 0),
        ("19 letters", String(repeating: "a", count: 19), 19),
        ("20 letters", String(repeating: "a", count: 20), 20),
        ("19 letters between whitespace", "  " + String(repeating: "a", count: 19) + "\n\t ", 19),
        ("text with emoji", "Dark mode please 👍🏽🇪🇸👨‍👩‍👧", 26),
        ("19 emoji", String(repeating: "👍", count: 19), 19),
        ("20 emoji", String(repeating: "👍", count: 20), 20),
        ("whitespace only", "   \n\t  ", 0),
        ("no-break spaces only", String(repeating: "\u{00A0}", count: 25), 0),
        ("accents", "ñandú café añadir más", 21),
    ]

    // MARK: - /config

    func testConfigReadsRequireDescriptionTrueFalseAndAbsent() throws {
        XCTAssertTrue(try settings(#"{ "require_description": true }"#).requireDescription)
        XCTAssertFalse(try settings(#"{ "require_description": false }"#).requireDescription)
        XCTAssertFalse(try settings(#"{ "require_email": true }"#).requireDescription, "a server that predates the field")
        XCTAssertFalse(try settings(#"{ "require_description": "yes" }"#).requireDescription, "unreadable")
        XCTAssertFalse(try settings(#"{ "require_description": null }"#).requireDescription, "null")
        XCTAssertFalse(WidgetConfig.Settings.whenTheServerSaysNothing.requireDescription)
    }

    /// `/config` answering sets what the form follows; a new `configure`
    /// starts over, and a `/config` without the field leaves it off.
    @MainActor
    func testConfigSetsTheRequirementTheFormFollows() async throws {
        let requirement = BoardDescriptionRequirement.shared
        state.enqueue(.json(statusCode: 200, string: #"{ "settings": { "require_description": true } }"#))
        await Feedzzie.bootstrapConfigForTesting(using: makeClient()).value
        XCTAssertTrue(requirement.isRequired, "on")

        state.enqueue(.json(statusCode: 200, string: #"{ "settings": { "require_email": true } }"#))
        let next = Feedzzie.bootstrapConfigForTesting(using: makeClient())
        XCTAssertFalse(requirement.isRequired, "a new configure starts over")
        await next.value
        XCTAssertFalse(requirement.isRequired, "absent: off")

        state.enqueue(.json(statusCode: 200, string: #"{ "settings": { "require_description": true } }"#))
        await Feedzzie.bootstrapConfigForTesting(using: makeClient()).value
        state.enqueue(.json(statusCode: 500, string: "{}"))
        state.enqueue(.json(statusCode: 500, string: "{}"))
        await Feedzzie.bootstrapConfigForTesting(using: makeClient()).value
        XCTAssertFalse(requirement.isRequired, "a /config that fails: off")
    }

    // MARK: - Counting as the server does

    func testTheLengthIsTheServersCodePointsOfTheTrimmedText() {
        for (name, text, length) in Self.serverLengths {
            XCTAssertEqual(BoardDescriptionRequirement.length(of: text), length, name)
            XCTAssertEqual(BoardDescriptionRequirement.isLongEnough(text), length >= 20, name)
        }
        XCTAssertEqual(BoardDescriptionRequirement.minimumLength, 20)
    }

    // MARK: - The form

    @MainActor
    func testSubmitIsDisabledUntilARequiredDescriptionIsLongEnough() {
        func canSubmit(_ description: String, required: Bool = true) -> Bool {
            SubmitIdeaView.canSubmit(
                title: "Dark mode", email: "", emailRequirement: .none, isSubmitting: false,
                asksForRules: false, acceptsRules: false, description: description, requiresDescription: required
            )
        }
        for (name, text, length) in Self.serverLengths {
            XCTAssertEqual(canSubmit(text), length >= 20, name)
            XCTAssertTrue(canSubmit(text, required: false), "not required: \(name)")
        }
        // The other conditions still hold with a long enough description.
        let twenty = String(repeating: "a", count: 20)
        XCTAssertFalse(SubmitIdeaView.canSubmit(
            title: " ", email: "", emailRequirement: .none, isSubmitting: false,
            asksForRules: false, acceptsRules: false, description: twenty, requiresDescription: true
        ), "no title")
        XCTAssertFalse(SubmitIdeaView.canSubmit(
            title: "Dark mode", email: "", emailRequirement: .required, isSubmitting: false,
            asksForRules: false, acceptsRules: false, description: twenty, requiresDescription: true
        ), "no required email")
        XCTAssertFalse(SubmitIdeaView.canSubmit(
            title: "Dark mode", email: "", emailRequirement: .none, isSubmitting: true,
            asksForRules: false, acceptsRules: false, description: twenty, requiresDescription: true
        ), "in flight")
        XCTAssertFalse(SubmitIdeaView.canSubmit(
            title: "Dark mode", email: "", emailRequirement: .none, isSubmitting: false,
            asksForRules: true, acceptsRules: false, description: twenty, requiresDescription: true
        ), "rules not agreed to")
    }

    /// Without the setting, "Submit" is what it was: the call of before, with
    /// no description, and a title-only idea.
    @MainActor
    func testWithoutTheSettingSubmitIsAsBefore() {
        XCTAssertTrue(SubmitIdeaView.canSubmit(
            title: "Dark mode", email: "", emailRequirement: .none, isSubmitting: false,
            asksForRules: false, acceptsRules: false
        ))
        XCTAssertFalse(SubmitIdeaView.canSubmit(
            title: "Dark mode", email: " ", emailRequirement: .required, isSubmitting: false,
            asksForRules: false, acceptsRules: false
        ))
        XCTAssertTrue(SubmitIdeaView.canSubmit(
            title: "Dark mode", email: "", emailRequirement: .optional, isSubmitting: false,
            asksForRules: false, acceptsRules: false
        ))
    }

    /// The field drops "(optional)" when the board requires a description,
    /// and keeps the text of before otherwise.
    @MainActor
    func testTheDescriptionFieldReadsRequiredOnlyWithTheSetting() throws {
        XCTAssertEqual(
            SubmitIdeaView.descriptionPlaceholder(requiresDescription: false),
            FZStrings.string("feedzzie.submit.field.description")
        )
        XCTAssertEqual(
            SubmitIdeaView.descriptionPlaceholder(requiresDescription: true),
            FZStrings.string("feedzzie.submit.field.descriptionRequired")
        )
        XCTAssertEqual(try english("feedzzie.submit.field.descriptionRequired"), "Description")
        let minimum = try english("feedzzie.submit.description.minimum")
        XCTAssertEqual(
            String(format: minimum, locale: Locale(identifier: "en"), 20),
            "Required: at least 20 characters."
        )
    }

    @MainActor
    func testTheFormFollowsTheBoardsRequirement() {
        let requirement = BoardDescriptionRequirement()
        let form = SubmitIdeaView(viewModel: makeVM(requiresDescription: false), tint: .indigo,
                                  descriptionRequirement: requirement)
        XCTAssertFalse(form.requiresDescription)
        requirement.isRequired = true
        XCTAssertTrue(form.requiresDescription)
    }

    /// A refusal, a 429 included, keeps the form open with what the user
    /// wrote; only a sent idea, or one that waits to be sent, closes it.
    @MainActor
    func testOnlyASentOrSavedIdeaClosesTheForm() {
        let idea = Idea(id: "1", title: "Dark mode", description: nil, status: .open,
                        voteCount: 0, commentCount: 0, createdAt: Date(), topic: nil)
        XCTAssertTrue(SubmitIdeaView.closes(after: .sent(idea)))
        XCTAssertTrue(SubmitIdeaView.closes(after: .savedToSend))
        XCTAssertFalse(SubmitIdeaView.closes(after: .failed))
    }

    // MARK: - The view model's own check

    @MainActor
    func testARequiredDescriptionTooShortFailsWithoutARoundTrip() async {
        let message = FeedbackListVM.descriptionTooShortMessage
        for (name, text, length) in Self.serverLengths where length < 20 {
            let vm = makeVM(requiresDescription: true)
            let outcome = await vm.submitIdea(
                title: "Dark mode", description: text, email: nil, acceptingRulesVersion: nil, idempotencyKey: "K"
            )
            XCTAssertEqual(outcome, .failed, name)
            XCTAssertEqual(vm.errorMessage, message, name)
        }
        let vm = makeVM(requiresDescription: true)
        let idea = await vm.submitIdea(title: "Dark mode", description: nil, email: nil)
        XCTAssertNil(idea, "no description")
        XCTAssertEqual(vm.errorMessage, message, "no description")
        XCTAssertTrue(postedIdeas.isEmpty, "nothing is sent")
    }

    @MainActor
    func testALongEnoughDescriptionIsSent() async throws {
        for (name, text, length) in Self.serverLengths where length >= 20 {
            state.reset()
            state.enqueue(createdIdea)
            let vm = makeVM(requiresDescription: true)
            let outcome = await vm.submitIdea(
                title: "Dark mode", description: text, email: nil, acceptingRulesVersion: nil, idempotencyKey: "K"
            )
            XCTAssertEqual(outcome, .sent(try XCTUnwrap(vm.ideas.first, name)), name)
            XCTAssertNil(vm.errorMessage, name)
            let body = try XCTUnwrap(postedIdeas.first?.httpBody, name)
            let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any], name)
            XCTAssertEqual(sent["description"] as? String, text.trimmingCharacters(in: .whitespacesAndNewlines), name)
        }
    }

    /// Without the setting a title-only idea is sent, as before, and the
    /// required email still fails first.
    @MainActor
    func testWithoutTheSettingATitleOnlyIdeaIsSent() async {
        state.enqueue(createdIdea)
        let vm = makeVM(requiresDescription: false)
        let idea = await vm.submitIdea(title: "Dark mode", description: nil, email: nil)
        XCTAssertNotNil(idea)
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(postedIdeas.count, 1)

        Feedzzie.config.emailField = .required
        let other = makeVM(requiresDescription: true)
        _ = await other.submitIdea(title: "Dark mode", description: nil, email: nil)
        XCTAssertEqual(other.errorMessage, FZStrings.string("feedzzie.error.emailRequired"), "the email comes first")
        XCTAssertEqual(postedIdeas.count, 1)
    }

    // MARK: - The server's refusals

    /// The server's 400 about the description (a board that turned the
    /// setting on after `/config` answered) says the SDK's own words.
    @MainActor
    func testTheServersDescriptionRefusalsAreLocalized() async throws {
        for reason in ["Description is required", "Description must be at least 20 characters"] {
            state.reset()
            state.enqueue(.json(statusCode: 400, string: #"{ "error": "\#(reason)" }"#))
            let vm = makeVM(requiresDescription: false)
            let outcome = await vm.submitIdea(
                title: "Dark mode", description: "Short", email: nil, acceptingRulesVersion: nil, idempotencyKey: "K"
            )
            XCTAssertEqual(outcome, .failed, reason)
            XCTAssertEqual(vm.errorMessage, FeedbackListVM.descriptionTooShortMessage, reason)
            XCTAssertNotEqual(vm.errorMessage, reason)
        }
        XCTAssertEqual(
            String(format: try english("feedzzie.error.descriptionTooShort"), locale: Locale(identifier: "en"), 20),
            "Describe your idea in at least 20 characters."
        )
        // Another 400 still says the server's words, as before.
        state.reset()
        state.enqueue(.json(statusCode: 400, string: #"{ "error": "Title is too long" }"#))
        let vm = makeVM(requiresDescription: false)
        _ = await vm.submitIdea(title: "Dark mode", description: nil, email: nil)
        XCTAssertEqual(vm.errorMessage, "Title is too long")
    }

    /// A 429 says no more ideas can be sent for now and about when to try
    /// again, from `Retry-After`; the daily limit, the hourly one per network
    /// and the anti-fraud check read the same, whatever the server's text.
    @MainActor
    func testA429SaysTheLimitAndWhenToTryAgain() async throws {
        let cases: [(retryAfter: String?, expected: String)] = [
            ("18000", FZStrings.format("feedzzie.error.ideaLimit.hours", 5)),
            ("86400", FZStrings.format("feedzzie.error.ideaLimit.hours", 24)),
            ("86000", FZStrings.format("feedzzie.error.ideaLimit.hours", 24)),
            ("1200", FZStrings.format("feedzzie.error.ideaLimit.minutes", 20)),
            (nil, FZStrings.string("feedzzie.error.ideaLimit")),
        ]
        let bodies = [
            #"{ "error": "You've reached the limit of 3 ideas per day. Please try again later.", "retryAfter": 18000 }"#,
            #"{ "error": "Rate limit exceeded" }"#,
            "",
        ]
        for (retryAfter, expected) in cases {
            for body in bodies {
                let name = "\(retryAfter ?? "no Retry-After") \(body)"
                state.reset()
                let headers = retryAfter.map { ["Retry-After": $0] } ?? [:]
                state.enqueue(MockResponse(statusCode: 429, headers: headers, body: Data(body.utf8)))
                let vm = makeVM(requiresDescription: false)
                let idea = await vm.submitIdea(title: "Dark mode", description: nil, email: nil)
                XCTAssertNil(idea, name)
                XCTAssertEqual(vm.errorMessage, expected, name)
                let shown = try XCTUnwrap(vm.errorMessage, name)
                XCTAssertFalse(shown.contains("Rate limit"), name)
                XCTAssertFalse(shown.contains("reached the limit of 3"), name)
                XCTAssertFalse(shown.contains("\(retryAfter ?? "-")s"), name)
            }
        }
    }

    /// The new-idea form gets the 429 as a refusal: the outcome keeps it
    /// open, with what the user wrote, and its alert says the limit, as it
    /// says any other refusal.
    @MainActor
    func testTheFormGetsThe429AsARefusalWithItsAlert() async {
        state.enqueue(MockResponse(statusCode: 429, headers: ["Retry-After": "18000"]))
        let vm = makeVM(requiresDescription: false)
        let outcome = await vm.submitIdea(
            title: "Dark mode", description: nil, email: nil, acceptingRulesVersion: nil, idempotencyKey: "K"
        )
        XCTAssertEqual(outcome, .failed)
        XCTAssertFalse(SubmitIdeaView.closes(after: outcome))
        XCTAssertEqual(vm.errorMessage, FZStrings.format("feedzzie.error.ideaLimit.hours", 5))

        state.enqueue(.json(statusCode: 400, string: #"{ "error": "Description is required" }"#))
        let other = await vm.submitIdea(
            title: "Dark mode", description: nil, email: nil, acceptingRulesVersion: nil, idempotencyKey: "K"
        )
        XCTAssertEqual(other, .failed)
        XCTAssertEqual(vm.errorMessage, FeedbackListVM.descriptionTooShortMessage)
    }

    /// The wait reads the way a person says it, in English as in every
    /// language's plural rules.
    @MainActor
    func testTheWaitIsRoundedTheWayAPersonSaysIt() throws {
        let hours = try english("feedzzie.error.ideaLimit.hours")
        let minutes = try english("feedzzie.error.ideaLimit.minutes")
        let en = Locale(identifier: "en")
        XCTAssertEqual(
            String(format: hours, locale: en, 5),
            "No more ideas can be sent for now. Try again in about 5 hours."
        )
        XCTAssertEqual(
            String(format: hours, locale: en, 1),
            "No more ideas can be sent for now. Try again in about 1 hour."
        )
        XCTAssertEqual(
            String(format: minutes, locale: en, 1),
            "No more ideas can be sent for now. Try again in about 1 minute."
        )
        XCTAssertEqual(
            try english("feedzzie.error.ideaLimit"),
            "No more ideas can be sent for now. Try again later."
        )

        let rounded: [(TimeInterval?, String)] = [
            (18_000, FZStrings.format("feedzzie.error.ideaLimit.hours", 5)),
            (86_400, FZStrings.format("feedzzie.error.ideaLimit.hours", 24)),
            (5_400, FZStrings.format("feedzzie.error.ideaLimit.hours", 2)),
            (3_599, FZStrings.format("feedzzie.error.ideaLimit.hours", 1)),
            (3_540, FZStrings.format("feedzzie.error.ideaLimit.minutes", 59)),
            (125, FZStrings.format("feedzzie.error.ideaLimit.minutes", 3)),
            (30, FZStrings.format("feedzzie.error.ideaLimit.minutes", 1)),
            (nil, FZStrings.string("feedzzie.error.ideaLimit")),
            (0, FZStrings.string("feedzzie.error.ideaLimit")),
            (-5, FZStrings.string("feedzzie.error.ideaLimit")),
            (1e21, FZStrings.format("feedzzie.error.ideaLimit.hours", 10_000)),
            (.greatestFiniteMagnitude, FZStrings.format("feedzzie.error.ideaLimit.hours", 10_000)),
        ]
        for (retryAfter, expected) in rounded {
            XCTAssertEqual(
                FeedbackListVM.ideaLimitMessage(retryAfter: retryAfter), expected, "\(String(describing: retryAfter))"
            )
        }
    }

    /// The counts of the new texts follow each language's plural rules.
    func testTheNewTextsFollowPluralRules() throws {
        func rendered(_ key: String, _ language: String, _ count: Int) throws -> String {
            let path = try XCTUnwrap(Bundle.module.path(forResource: language, ofType: "lproj"))
            let template = try XCTUnwrap(Bundle(path: path)).localizedString(forKey: key, value: nil, table: nil)
            return String(format: template, locale: Locale(identifier: language), count)
        }
        let hours: [String: [Int: String]] = [
            "es": [1: "1 hora.", 5: "5 horas."],
            "cs": [1: "1 hodinu.", 3: "3 hodiny.", 5: "5 hodin.", 24: "24 hodin."],
            "pl": [1: "1 godzinę.", 3: "3 godziny.", 5: "5 godzin.", 24: "24 godziny."],
            "uk": [1: "1 годину.", 3: "3 години.", 5: "5 годин.", 21: "21 годину."],
            "fr": [1: "1 heure.", 5: "5 heures."],
            "de": [1: "1 Stunde noch einmal.", 5: "5 Stunden noch einmal."],
        ]
        for (language, cases) in hours {
            for (count, ending) in cases {
                let text = try rendered("feedzzie.error.ideaLimit.hours", language, count)
                XCTAssertTrue(text.hasSuffix(ending), "\(language) \(count): \(text)")
            }
        }
        XCTAssertEqual(
            try rendered("feedzzie.error.ideaLimit.hours", "es", 5),
            "Por ahora no se pueden enviar más ideas. Vuelve a intentarlo en aproximadamente 5 horas."
        )
        let minimum: [String: String] = [
            "es": "Obligatoria: al menos 20 caracteres.",
            "cs": "Povinné: alespoň 20 znaků.",
            "pl": "Wymagany: co najmniej 20 znaków.",
            "uk": "Обов’язково: щонайменше 20 символів.",
        ]
        for (language, text) in minimum {
            XCTAssertEqual(try rendered("feedzzie.submit.description.minimum", language, 20), text, language)
        }
    }
}
