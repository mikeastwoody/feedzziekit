import XCTest

/// Walks the QuickStart app as a person would: Settings › Suggestions pushes
/// the board, the "+" opens the new-idea form and sends an idea, the row's
/// badge and the board's bell count an idea that moved forward, and the board
/// in a sheet closes from "Done". The app answers from the Example app's stub
/// server (`QUICKSTART_STUB=1`, see TestHooks.swift), never from
/// feedzzie.com.
///
/// Screenshots go to `QUICKSTART_SCREENSHOT_DIR` when the run passes it, as
/// `TEST_RUNNER_QUICKSTART_SCREENSHOT_DIR=<dir>` in xcodebuild's environment,
/// and are attached to the result bundle either way.
final class QuickStartUITests: XCTestCase {

    /// The ideas the device voted on, as the stub's `POST /votes/batch`
    /// answers them: both "open" on the board at first.
    private static let voted = "idea-dark-mode,idea-watch-app"
    /// On a later launch: "Dark mode" moved forward, "Watch app" was closed.
    /// Only the first makes a notification: an idea the person only voted on
    /// says nothing when it is declined.
    private static let moved = "idea-dark-mode=planned,idea-watch-app=closed"

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Launching

    /// Launches the app on the stub server, `fresh` as a new install.
    @MainActor
    private func launch(
        fresh: Bool,
        language: String = "en",
        environment: [String: String] = [:]
    ) -> XCUIApplication {
        launchQuickStart(
            language: language,
            environment: [
                "QUICKSTART_STUB": "1",
                "QUICKSTART_FRESH": fresh ? "1" : "0",
            ].merging(environment) { $1 }
        )
    }

    /// A first launch follows the two voted ideas at "open" from the board;
    /// the second serves them moved, so one notification is unread.
    @MainActor
    private func launchWithOneIdeaMoved() -> XCUIApplication {
        let first = launch(fresh: true, environment: ["FZ_DEMO_VOTED": Self.voted])
        openTheBoard(in: first)
        XCTAssertTrue(row("Dark mode", in: first).waitForExistence(timeout: 10), "the board's first page")
        let bell = first.buttons["feedzzie.list.notifications"]
        XCTAssertTrue(bell.waitForExistence(timeout: 5), "the bell")
        XCTAssertTrue(eventually(timeout: 5) { unread(bell) == "" }, "nothing unread at first")
        // Time for the board to record the two votes it was told of.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        first.terminate()
        return launch(fresh: false, environment: ["FZ_DEMO_VOTED": Self.voted, "FZ_DEMO_STATUS": Self.moved])
    }

    // MARK: - Elements

    /// The board's row whose texts start with `title`.
    @MainActor
    private func row(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// The bell's value: its unread count ("1 unread"; from iOS 26 the bar's
    /// own badge says "1 item"), or "" with nothing unread.
    @MainActor
    private func unread(_ bell: XCUIElement) -> String {
        (bell.value as? String) ?? ""
    }

    /// Whether Settings › Suggestions shows the badge "1": in the row's label
    /// or value, or as a text of its own, wherever the system puts it.
    @MainActor
    private func showsOneUnread(in app: XCUIApplication) -> Bool {
        let row = suggestions(in: app)
        let texts = [row.label, (row.value as? String) ?? ""]
            + row.staticTexts.allElementsBoundByIndex.map(\.label)
        return texts.contains { $0.contains("1") } || app.staticTexts["1"].exists
    }

    // MARK: - Tests

    /// Step 5: the board is pushed from Settings, with the bell of step 6 in
    /// its bar. Its "+" opens the new-idea form with the board's rules, on by
    /// default; agreed to, the idea is sent and goes on top of the board. The
    /// back button returns to Settings.
    @MainActor
    func testThePushedBoardSendsAnIdea() {
        let app = launch(fresh: true, environment: ["FZ_DEMO_VOTED": ""])
        openTheBoard(in: app)
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), "the board's first page")
        XCTAssertTrue(app.buttons["feedzzie.list.notifications"].exists, "the bell")
        XCTAssertFalse(app.buttons["feedzzie.screen.done"].exists, "pushed, the board has no Done")
        snapshot("1-board")

        app.buttons["feedzzie.list.newIdea"].tap()
        let title = app.descendants(matching: .any)["feedzzie.submit.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the new-idea form")
        let submit = app.buttons["feedzzie.submit.confirm"]
        XCTAssertFalse(submit.isEnabled, "nothing written yet")
        title.tap()
        title.typeText("Export my data as CSV")
        // A long drag on the form puts the keyboard away and shows the rules.
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        XCTAssertTrue(waitForGone(app.keyboards.firstMatch), "the keyboard is away")
        let rules = app.switches["feedzzie.submit.rules.accept"]
        XCTAssertTrue(rules.waitForExistence(timeout: 5), "the board's rules, on by default")
        XCTAssertFalse(submit.isEnabled, "the rules are not agreed to yet")
        snapshot("2-new-idea-form")

        rules.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(eventually { submit.isEnabled }, "the rules are agreed to")
        submit.tap()
        XCTAssertTrue(waitForGone(title), "the form closes")
        XCTAssertTrue(row("Export my data as CSV", in: app).waitForExistence(timeout: 10), "the idea is on the board")

        goBack(in: app)
        XCTAssertTrue(eventually { suggestions(in: app).isHittable }, "back in Settings")
    }

    /// Step 6: an idea the person voted on moved forward. Settings shows the
    /// badge from `Feedzzie.ideaUpdatesCount()`, the board's bell counts it,
    /// and "Notifications" lists it unread. Opening it reads it, and the
    /// badge is gone back in Settings: `.task` read the count again.
    @MainActor
    func testTheBadgeAndTheBellCountAnIdeaThatMovedForward() {
        let app = launchWithOneIdeaMoved()
        XCTAssertTrue(suggestions(in: app).waitForExistence(timeout: 15))
        XCTAssertTrue(eventually(timeout: 10) { showsOneUnread(in: app) }, "the badge: \(suggestions(in: app).debugDescription)")
        snapshot("3-settings-badge")

        openTheBoard(in: app)
        let bell = app.buttons["feedzzie.list.notifications"]
        XCTAssertTrue(bell.waitForExistence(timeout: 5))
        XCTAssertTrue(eventually(timeout: 10) { unread(bell).hasPrefix("1 ") }, "bell value: \(unread(bell))")
        bell.tap()

        let rows = app.buttons.matching(identifier: "feedzzie.notifications.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5), "Notifications")
        XCTAssertEqual(rows.count, 1, "only the idea that moved forward")
        let line = rows.firstMatch
        XCTAssertTrue(line.label.hasPrefix("Unread, Dark mode, Planned, You voted"), line.label)
        snapshot("4-notifications")

        line.tap()
        XCTAssertTrue(app.buttons["feedzzie.detail.vote"].waitForExistence(timeout: 5), "the idea opens")
        goBack(in: app)
        XCTAssertTrue(eventually { line.label.hasPrefix("Dark mode, Planned, You voted") }, "read: \(line.label)")
        goBack(in: app)
        XCTAssertTrue(eventually { unread(bell) == "" }, "the bell has nothing unread: \(unread(bell))")
        goBack(in: app)
        XCTAssertTrue(eventually { suggestions(in: app).isHittable }, "back in Settings")
        XCTAssertTrue(eventually(timeout: 5) { !showsOneUnread(in: app) }, "no badge: \(suggestions(in: app).debugDescription)")
    }

    /// Step 5's sheet: `FeedbackScreen` closes from "Done", and the sheet's
    /// `onDismiss` reads the count again, so "Mark all as read" there takes
    /// the badge away.
    @MainActor
    func testTheBoardInASheetClosesFromDoneAndTheBadgeFollows() {
        let app = launchWithOneIdeaMoved()
        XCTAssertTrue(suggestions(in: app).waitForExistence(timeout: 15))
        XCTAssertTrue(eventually(timeout: 10) { showsOneUnread(in: app) }, "the badge")

        app.buttons["quickstart.suggestionsSheet"].tap()
        let done = app.buttons["feedzzie.screen.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 15), "the board in a sheet, with Done")
        let bell = app.buttons["feedzzie.list.notifications"]
        XCTAssertTrue(bell.waitForExistence(timeout: 5))
        XCTAssertTrue(eventually(timeout: 10) { unread(bell).hasPrefix("1 ") }, "bell value: \(unread(bell))")
        bell.tap()

        let markAll = app.buttons["feedzzie.notifications.markAll"]
        XCTAssertTrue(markAll.waitForExistence(timeout: 5), "Mark all as read")
        markAll.tap()
        XCTAssertTrue(app.staticTexts["Earlier"].waitForExistence(timeout: 5), "read")
        goBack(in: app)
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(waitForGone(done), "Done closes the sheet")
        XCTAssertTrue(eventually(timeout: 5) { !showsOneUnread(in: app) }, "no badge: \(suggestions(in: app).debugDescription)")
    }

    /// Step 8: with the languages in `CFBundleLocalizations`, the board
    /// follows the app's language.
    @MainActor
    func testTheBoardSpeaksTheAppsLanguage() {
        let app = launch(fresh: true, language: "es", environment: ["FZ_DEMO_VOTED": ""])
        openTheBoard(in: app)
        let bell = app.buttons["feedzzie.list.notifications"]
        XCTAssertTrue(bell.waitForExistence(timeout: 5))
        XCTAssertEqual(bell.label, "Notificaciones")
        XCTAssertTrue(
            eventually { app.navigationBars["Comentarios"].exists || app.navigationBars.staticTexts["Comentarios"].exists },
            "the board's title in Spanish: \(app.navigationBars.firstMatch.debugDescription)"
        )
        snapshot("5-board-es")
    }
}
