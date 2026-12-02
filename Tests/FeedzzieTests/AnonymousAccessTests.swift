import Combine
import SwiftUI
import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.3.2: the board's `/config` says whether an anonymous person
/// can vote and send an idea (`allow_anonymous_votes`,
/// `allow_anonymous_submissions`), and the SDK's views follow it. Everything is
/// allowed until `/config` answers, after one that fails and for a field it
/// leaves out, and each `configure` starts over.
final class AnonymousAccessTests: XCTestCase {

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

    private func makeClient() -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: 0
        )
    }

    /// A `/config` body with the two switches as given: `nil` leaves one out.
    private func configBody(votes: Any?, submissions: Any?) throws -> String {
        var settings: [String: Any] = ["primary_color": "#112233", "show_branding": false]
        settings["allow_anonymous_votes"] = votes
        settings["allow_anonymous_submissions"] = submissions
        let config: [String: Any] = ["organization": ["name": "Acme", "slug": "acme"], "settings": settings]
        return String(decoding: try JSONSerialization.data(withJSONObject: config), as: UTF8.self)
    }

    /// The SDK's `/config` bootstrap against a board that answers `body`.
    @MainActor
    private func bootstrap(answering body: String) async {
        state.enqueue(.json(statusCode: 200, string: body))
        await Feedzzie.bootstrapConfigForTesting(using: makeClient()).value
    }

    @MainActor
    private func assertAccess(votes: Bool, submissions: Bool, _ message: String = "", line: UInt = #line) {
        XCTAssertEqual(BoardAnonymousAccess.shared.allowsVotes, votes, "votes: \(message)", line: line)
        XCTAssertEqual(BoardAnonymousAccess.shared.allowsSubmissions, submissions, "submissions: \(message)", line: line)
    }

    // MARK: - The bootstrap

    @MainActor
    func testBeforeAnyConfigEverythingIsAllowed() {
        Feedzzie.reset()
        assertAccess(votes: true, submissions: true)
        XCTAssertTrue(BoardAnonymousAccess().allowsVotes)
        XCTAssertTrue(BoardAnonymousAccess().allowsSubmissions)
    }

    /// Each switch off turns off what it names, and only that.
    @MainActor
    func testEachSwitchOffTurnsOffWhatItNames() async throws {
        await bootstrap(answering: try configBody(votes: false, submissions: true))
        assertAccess(votes: false, submissions: true, "votes off")

        await bootstrap(answering: try configBody(votes: true, submissions: false))
        assertAccess(votes: true, submissions: false, "submissions off")

        await bootstrap(answering: try configBody(votes: false, submissions: false))
        assertAccess(votes: false, submissions: false, "both off")
    }

    /// Both on, as a board that had them off and turned them on again.
    @MainActor
    func testBothOnAllowEverything() async throws {
        await bootstrap(answering: try configBody(votes: false, submissions: false))
        assertAccess(votes: false, submissions: false)

        await bootstrap(answering: try configBody(votes: true, submissions: true))
        assertAccess(votes: true, submissions: true)
    }

    /// A field left out, `null` or of another type allows what it names: the
    /// server said nothing against it. The other switch still counts.
    @MainActor
    func testAFieldMissingOrUnreadableAllowsWhatItNames() async throws {
        for unreadable: Any? in [nil, NSNull(), "false", 0] {
            let name = String(describing: unreadable)
            await bootstrap(answering: try configBody(votes: unreadable, submissions: false))
            assertAccess(votes: true, submissions: false, name)

            await bootstrap(answering: try configBody(votes: false, submissions: unreadable))
            assertAccess(votes: false, submissions: true, name)

            await bootstrap(answering: try configBody(votes: unreadable, submissions: unreadable))
            assertAccess(votes: true, submissions: true, name)
        }
    }

    /// A `/config` with no settings, or no object at all that reads as one,
    /// allows everything.
    @MainActor
    func testAConfigWithNoSettingsAllowsEverything() async throws {
        for body in ["{}", #"{ "settings": null }"#, #"{ "settings": 12 }"#] {
            await bootstrap(answering: try configBody(votes: false, submissions: false))
            assertAccess(votes: false, submissions: false, body)

            await bootstrap(answering: body)
            assertAccess(votes: true, submissions: true, body)
        }
    }

    /// A `/config` that fails, on the connection or on the server, allows
    /// everything, also after a `configure` whose board had said off.
    @MainActor
    func testAConfigThatFailsAllowsEverything() async throws {
        let failures: [MockResponse] = [
            .failure(.notConnectedToInternet),
            .failure(.networkConnectionLost),
            .failure(.timedOut),
            .json(statusCode: 500, string: #"{ "error": "Something went wrong" }"#),
            .json(statusCode: 401, string: #"{ "error": "Invalid key" }"#),
            .json(statusCode: 200, string: "not json"),
        ]
        for failure in failures {
            await bootstrap(answering: try configBody(votes: false, submissions: false))
            assertAccess(votes: false, submissions: false, "\(failure)")

            state.enqueue(failure)
            await Feedzzie.bootstrapConfigForTesting(using: makeClient()).value

            assertAccess(votes: true, submissions: true, "\(failure)")
            XCTAssertEqual(state.capturedRequests.last?.url?.path, "/api/widget/config", "\(failure)")
        }
    }

    /// The next `configure` starts over at once, before its `/config` answers,
    /// and then follows the new board.
    @MainActor
    func testTheNextConfigureStartsOver() async throws {
        await bootstrap(answering: try configBody(votes: false, submissions: false))
        assertAccess(votes: false, submissions: false, "the first board")

        state.enqueue(.json(statusCode: 200, string: try configBody(votes: true, submissions: false)))
        let next = Feedzzie.bootstrapConfigForTesting(using: makeClient())
        assertAccess(votes: true, submissions: true, "a new configure, not answered yet")
        await next.value
        assertAccess(votes: true, submissions: false, "the new board answered")
    }

    /// `Feedzzie.configure` itself starts over, whatever the board before said.
    @MainActor
    func testConfigureStartsOverAtOnce() async throws {
        await bootstrap(answering: try configBody(votes: false, submissions: false))
        assertAccess(votes: false, submissions: false)

        try Feedzzie.configure(apiKey: "fz_pub_other", environment: .custom(URL(string: "https://feedzzie.test")!))

        assertAccess(votes: true, submissions: true, "before its /config answers")
    }

    /// A key the SDK refuses configures nothing, so it changes nothing.
    @MainActor
    func testARefusedKeyLeavesTheBoardAsItWas() async throws {
        await bootstrap(answering: try configBody(votes: false, submissions: false))

        XCTAssertThrowsError(try Feedzzie.configure(apiKey: "fz_live_secret"))

        assertAccess(votes: false, submissions: false)
    }

    /// The rest of `/config` lands with the switches, as before them.
    @MainActor
    func testTheRestOfConfigStillLands() async throws {
        await bootstrap(answering: try configBody(votes: false, submissions: false))

        XCTAssertFalse(Feedzzie.config.showBranding)
        XCTAssertEqual(Feedzzie.theme.primaryColor, .init(hex: "#112233"))
    }

    /// The views' redraw: the switches publish a change when `/config` answers,
    /// after the reset that starts the bootstrap.
    @MainActor
    func testAnAnswerThatTurnsASwitchOffPublishesAChange() async throws {
        state.enqueue(.json(statusCode: 200, string: try configBody(votes: false, submissions: false)))
        let answer = Feedzzie.bootstrapConfigForTesting(using: makeClient())
        var changes = 0
        let watch = BoardAnonymousAccess.shared.objectWillChange.sink { changes += 1 }
        defer { watch.cancel() }

        await answer.value

        XCTAssertGreaterThan(changes, 0)
    }

    // MARK: - The row

    private let idea = Idea(id: "idea-1", title: "Dark mode", status: .open, voteCount: 48, commentCount: 0, createdAt: .now)

    /// With votes on the row has the vote and no count; off, the reverse.
    @MainActor
    func testTheRowShowsTheVoteOrTheCountBySwitch() {
        let viewModel = FeedbackListVM()
        let access = BoardAnonymousAccess()
        var row = IdeaRow(idea: idea, viewModel: viewModel, tint: .indigo, anonymousAccess: access).body
        XCTAssertEqual(reflectedValues(of: VoteButton.self, in: row).count, 1)
        XCTAssertEqual(reflectedValues(of: FZReadOnlyVoteCount.self, in: row).count, 0)

        access.allowsVotes = false
        row = IdeaRow(idea: idea, viewModel: viewModel, tint: .indigo, anonymousAccess: access).body
        XCTAssertEqual(reflectedValues(of: VoteButton.self, in: row).count, 0)
        XCTAssertEqual(reflectedValues(of: FZReadOnlyVoteCount.self, in: row).map(\.count), [48])
    }

    /// The count is as wide and as tall as the vote at every count and text
    /// size, with the theme's own icon too, so the text column beside it stays
    /// where it was when `/config` answers.
    @MainActor
    func testTheCountTakesTheVotesSlot() throws {
        for icon in ["chevron.up", "hand.thumbsup.fill"] {
            Feedzzie.theme.voteIcon = icon
            for count in [0, 7, 48, 1_234, 1_000_000] {
                for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
                    let name = "\(icon), \(count), \(size)"
                    let vote = VoteButton(count: count, isVoted: false, tint: .indigo) {}
                    let plain = FZReadOnlyVoteCount(count: count)
                    let plainWidth = try XCTUnwrap(renderedWidth(of: plain, size: size), name)
                    let voteWidth = try XCTUnwrap(renderedWidth(of: vote, size: size), name)
                    XCTAssertEqual(plainWidth, voteWidth, name)
                    let plainHeight = try XCTUnwrap(renderedHeight(of: plain, width: 120, size: size), name)
                    let voteHeight = try XCTUnwrap(renderedHeight(of: vote, width: 120, size: size), name)
                    XCTAssertEqual(plainHeight, voteHeight, name)
                }
            }
        }
    }

    // MARK: - The detail

    /// With votes on the detail's header has the vote and no line; off, the
    /// reverse, with the idea's own count.
    @MainActor
    func testTheDetailShowsTheVoteOrTheLineBySwitch() {
        var header = Feedzzie.IdeaDetailView(idea: idea).ideaHeader
        XCTAssertEqual(reflectedValues(of: FZDetailVoteButton.self, in: header).count, 1)
        XCTAssertEqual(reflectedValues(of: FZDetailVoteCount.self, in: header).count, 0)

        BoardAnonymousAccess.shared.allowsVotes = false
        header = Feedzzie.IdeaDetailView(idea: idea).ideaHeader
        XCTAssertEqual(reflectedValues(of: FZDetailVoteButton.self, in: header).count, 0)
        XCTAssertEqual(reflectedValues(of: FZDetailVoteCount.self, in: header).map(\.idea.id), ["idea-1"])
    }
}
