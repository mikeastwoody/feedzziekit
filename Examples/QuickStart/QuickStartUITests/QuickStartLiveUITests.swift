import XCTest

/// The QuickStart app against its real board: "QuickStart test" on
/// feedzzie.com, which reviews every idea before it is public.
///
/// These tests write to that board, an idea or a vote each time, so they run
/// only when asked, with `TEST_RUNNER_QUICKSTART_LIVE=1` in xcodebuild's
/// environment; otherwise they are skipped. Ideas they send are titled
/// "[Test] QuickStart guide check" and wait in the board's moderation.
final class QuickStartLiveUITests: XCTestCase {

    private static let ideaTitle = "[Test] QuickStart guide check"

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["QUICKSTART_LIVE"] == "1",
            "Writes to the real QuickStart test board: run with TEST_RUNNER_QUICKSTART_LIVE=1"
        )
    }

    /// Launches the app on feedzzie.com, as a new install of this device.
    @MainActor
    private func launchLive(fresh: Bool) -> XCUIApplication {
        launchQuickStart(environment: ["QUICKSTART_FRESH": fresh ? "1" : "0"])
    }

    /// The board loads from the server, the form's rules say the board reviews
    /// every idea (its `require_approval`, read by `configure`), and a sent
    /// idea shows to its sender as "In review", on the board and in "My
    /// ideas". "Notifications" opens, with nothing to say yet.
    @MainActor
    func testANewIdeaWaitsForReview() {
        let app = launchLive(fresh: true)
        openTheBoard(in: app)
        let loaded = app.descendants(matching: .any)["feedzzie.list.empty"]
        let firstRow = app.descendants(matching: .any).matching(identifier: "feedzzie.list.row").firstMatch
        XCTAssertTrue(eventually(timeout: 30) { loaded.exists || firstRow.exists }, "the board loaded from feedzzie.com")
        XCTAssertFalse(app.descendants(matching: .any)["feedzzie.list.loadError"].exists, "no load error")
        snapshot("live-1-board")

        app.buttons["feedzzie.list.newIdea"].tap()
        let title = app.descendants(matching: .any)["feedzzie.submit.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the new-idea form")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let sent = "\(Self.ideaTitle) \(stamp)"
        title.tap()
        title.typeText(sent)
        let description = app.descendants(matching: .any)["feedzzie.submit.description"].firstMatch
        description.tap()
        description.typeText("Sent by the QuickStart sample's UI test to check the iOS integration guide. Safe to delete.")
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        XCTAssertTrue(waitForGone(app.keyboards.firstMatch), "the keyboard is away")
        let rules = app.switches["feedzzie.submit.rules.accept"]
        XCTAssertTrue(rules.waitForExistence(timeout: 5), "the board's rules")
        let review = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "We review every idea before")).firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 10), "the rules say the board reviews every idea")
        snapshot("live-2-new-idea-form")
        rules.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let submit = app.buttons["feedzzie.submit.confirm"]
        XCTAssertTrue(eventually { submit.isEnabled }, "the rules are agreed to")
        submit.tap()
        XCTAssertTrue(waitForGone(title, timeout: 30), "the form closes once the server has the idea")

        let pending = app.descendants(matching: .any)["feedzzie.list.pendingRow"]
        XCTAssertTrue(pending.waitForExistence(timeout: 10), "the idea shows in review on the board")
        XCTAssertTrue(pending.label.contains(sent), pending.label)
        XCTAssertTrue(pending.label.contains("In review"), pending.label)
        snapshot("live-3-in-review")

        app.buttons["feedzzie.list.myIdeas"].tap()
        let mine = app.descendants(matching: .any).matching(identifier: "feedzzie.myIdeas.row")
            .matching(NSPredicate(format: "label BEGINSWITH %@", sent)).firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 15), "My ideas lists it")
        XCTAssertTrue(eventually(timeout: 15) { mine.label.contains("In review") }, mine.label)
        snapshot("live-4-my-ideas")
        goBack(in: app)

        let bell = app.buttons["feedzzie.list.notifications"]
        XCTAssertTrue(bell.waitForExistence(timeout: 10), "the bell")
        bell.tap()
        XCTAssertTrue(app.descendants(matching: .any)["feedzzie.notifications.empty"].waitForExistence(timeout: 10),
                      "Notifications, with none yet")
        snapshot("live-5-notifications")
    }

    /// A vote on the board's first public idea reaches the server: the vote
    /// shows cast. Skipped while the board has no public idea, as a board
    /// that reviews ideas has none until one is approved.
    @MainActor
    func testAVoteOnAPublicIdea() throws {
        let app = launchLive(fresh: false)
        openTheBoard(in: app)
        // Loaded: empty, with public ideas, or with only this device's ideas
        // in review.
        let empty = app.descendants(matching: .any)["feedzzie.list.empty"]
        let inReview = app.descendants(matching: .any)["feedzzie.list.pendingRow"]
        let firstRow = app.descendants(matching: .any).matching(identifier: "feedzzie.list.row").firstMatch
        XCTAssertTrue(
            eventually(timeout: 30) { empty.exists || inReview.exists || firstRow.exists },
            "the board loaded from feedzzie.com"
        )
        // Ideas in review show first: give the public ones a moment.
        _ = firstRow.waitForExistence(timeout: 5)
        try XCTSkipIf(!firstRow.exists, "The board has no public idea to vote on yet")

        // The first vote on the screen is the first public idea's.
        let vote = app.buttons.matching(identifier: "feedzzie.voteButton").firstMatch
        XCTAssertTrue(vote.waitForExistence(timeout: 5), "the row's vote")
        if vote.isSelected {
            // Voted on an earlier run: take it back first, so this run casts one.
            vote.tap()
            XCTAssertTrue(eventually(timeout: 10) { !vote.isSelected }, "the vote taken back")
        }
        vote.tap()
        XCTAssertTrue(eventually(timeout: 10) { vote.isSelected }, "the vote is cast")
        // Opened again, the board asks the server which ideas this person
        // voted on: still cast.
        goBack(in: app)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        app.terminate()
        let again = launchLive(fresh: false)
        openTheBoard(in: again)
        let row = again.descendants(matching: .any).matching(identifier: "feedzzie.list.row").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        let voteAgain = again.buttons.matching(identifier: "feedzzie.voteButton").firstMatch
        XCTAssertTrue(eventually(timeout: 15) { voteAgain.isSelected }, "the server kept the vote")
        snapshot("live-6-voted")
    }
}
