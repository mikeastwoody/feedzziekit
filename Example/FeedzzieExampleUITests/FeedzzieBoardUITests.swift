import UIKit
import XCTest

/// FeedzzieKit 0.2.0 in the demo app: the board pushed from the host's About
/// screen, its status tabs and order, the idea detail with its vote and "…"
/// menu, the new-idea sheet with "Cancel" and "Submit" in words, and the board
/// presented modally with "Done". Every screen is driven by accessibility
/// identifier against the demo's mock server.
///
/// FeedzzieKit 0.2.2: the board as Journal draws it (the title in the bar,
/// the tabs fixed under it, the round "+" at the bottom trailing corner,
/// coming back whole after the new-idea sheet) and a connection lost on its
/// loads (`FZ_DEMO_NETWORK`), which never raises an alert.
/// `testBoardChromeScreenshots` saves each of them in English and
/// Spanish, light and dark, at the default and the largest text size, the
/// board at its top and scrolled.
///
/// FeedzzieKit 0.2.3: `testLargestTextSizeScreenshots` saves the board with
/// the Hazlo app's ideas (`FZ_DEMO_CONTENT=hazlo`) in Spanish and German,
/// light and dark, at the default and the largest text size: at its top, at
/// its end, unable to load, and with the notice of a reload that failed.
///
/// FeedzzieKit 0.2.4: the list reaches the screen's bottom edge with the "+"
/// floating over it, and at its end the last row, a board that cannot load
/// and the empty board end above the "+" (`testTheListFillsTheScreen…`), on
/// the screen and in a sheet as the Hazlo app opens the board
/// (`FZ_DEMO_SCREEN=sheet-pushed`); the header holds still on short drags
/// (`testTheHeaderHoldsStill…`), and `testFullScreenListScreenshots` saves
/// the board in that sheet at its top, halfway down and at its end.
///
/// FeedzzieKit 0.3.0: with the SDK's defaults (`FZ_DEMO_SDK_DEFAULTS=1`) nothing
/// of the closed loop or the comments shows, a board that requires an email
/// (`FZ_DEMO_REQUIRE_EMAIL=on`) refuses the idea with the text kept and an
/// alert over the sheet, and the board opens on a server newer than the SDK
/// (`FZ_DEMO_SERVER=future`).
///
/// FeedzzieKit 0.3.0: the tabs hold still during each reload and are in their
/// place after several pulls, started on them or on the list
/// (`testTheTabsHoldStillThroughReloads…`), on the screen and in a sheet, at the
/// largest text size and on the pre-iOS 26 branch; an empty board, a failed
/// reload, a selected tab far along the row and a row scrolled by hand keep
/// them where they were, and a sideways swipe still scrolls the row
/// (`testASidewaysSwipeScrollsTheTabsAndATapSelectsOne`).
/// `FZ_DEMO_SLOW_RELOADS` makes a reload last, and `FZ_DEMO_TABS_WATCH` notes
/// the row while it runs.
///
/// FeedzzieKit 0.3.0: a second pull within ten seconds of the board's last load
/// sends no request, keeps the ideas and the tabs where they were, and its
/// indicator closes at once, in light and dark and at the largest text size
/// (`testASecondQuickPull…`). The tests above wait out those ten seconds
/// before each pull on the list that must reload (`waitOutTheRefreshCooldown`).
/// A pull on the roadmap whose reload outlasts it keeps the columns, with no
/// alert (`testASlowRoadmapPullKeepsTheColumnsWithNoAlert`).
///
/// FeedzzieKit 0.3.0: the new-idea sheet's rules say what the board does with
/// a new idea, as the demo's `/config` sends `require_approval`
/// (`FZ_DEMO_REQUIRE_APPROVAL`): reviewed before it is public, public at once,
/// or, from a server without the field, reviewed as before
/// (`testTheRulesSayWhatTheBoardDoes`). `testRulesScreenshots` saves each,
/// light and dark, at the largest text size and in Spanish.
///
/// FeedzzieKit 0.3.0: "My ideas" opens from the person button in the board's
/// bar and shows each idea this device sent: in review, published with its
/// votes and status, and not published, as a device upgraded from 0.3.0 kept
/// them (`FZ_DEMO_MY_IDEAS=mixed`, `testMyIdeasShowsEachStateFromTheBoard`),
/// and nothing until an idea is sent, which then shows in review there and on
/// the board (`testMyIdeasIsEmptyUntilAnIdeaIsSent`). `testMyIdeasScreenshots`
/// saves the screen in Spanish and English, light and dark, at the default and
/// the largest text size, and empty, each named after the iOS version it ran
/// on.
///
/// FeedzzieKit Unreleased: the branding footer, the Feedzzie sign before its
/// text, ends the board's list, the new-idea sheet and the roadmap, with
/// nothing pinned at the bottom: one button with the link trait, at least
/// 44 pt tall, that the board's "+" does not cover
/// (`testTheBrandingFooterEndsTheBoardTheSheetAndTheRoadmap`), and on none of
/// them with branding off (`testWithBrandingOffNoScreenShowsTheFooter`).
/// In the new-idea sheet it sits at the sheet's foot, also with the board's
/// rules, and the keyboard covers it instead of lifting it
/// (`testTheSheetFooterSitsAtTheSheetsFootAndTheKeyboardCoversIt`).
/// `testBrandingFooterScreenshots` saves the three in Spanish, light and dark
/// and at the largest text size, in English, the sheet with the rules, and
/// with branding off.
///
/// FeedzzieKit 0.3.2: the "+" and the vote obey the board's
/// `allow_anonymous_submissions` and `allow_anonymous_votes`
/// (`FZ_DEMO_ALLOW_SUBMISSIONS`, `FZ_DEMO_ALLOW_VOTES`), each off and both off,
/// and everything shows by default and with `/config` down (`FZ_DEMO_CONFIG`).
/// A deep link does not open the form once `/config` has said off
/// (`FZ_DEMO_SCREEN=deep-link`), a form open before it answers
/// (`FZ_DEMO_SLOW_CONFIG`) stays open with what the person wrote, and the text
/// column does not move when it answers.
/// `testAnonymousAccessScreenshots` saves each state in light, dark and at the
/// largest text size, and `testReadOnlyCountThemeScreenshots` the count on the
/// demo's themes.
///
/// `testScreenshots` saves the board, the detail with its menu open and the
/// sheet in English and Spanish, light and dark, plus the board and detail at
/// the largest text size, to `FZ_SCREENSHOT_DIR` when the run passes it
/// (`TEST_RUNNER_FZ_SCREENSHOT_DIR=<dir> xcodebuild test …`), and attaches
/// them to the result bundle either way.
final class FeedzzieBoardUITests: XCTestCase {

    // MARK: - Launching

    private struct Variant {
        let language: String
        let appearance: String
        var largeText = false

        var name: String {
            "\(language)-\(appearance)" + (largeText ? "-ax5" : "")
        }
    }

    @MainActor
    private func launch(
        screen: String = "list",
        _ variant: Variant = Variant(language: "en", appearance: "light"),
        environment: [String: String] = [:]
    ) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "FZ_DEMO_SCREEN": screen,
            "FZ_DEMO_FRESH": "1",
            "FZ_DEMO_APPEARANCE": variant.appearance,
            "FZ_DEMO_SUPPORT_EMAIL": "support@example.com",
        ].merging(environment) { $1 }
        let locales = ["es": "es_ES", "de": "de_DE"]
        app.launchArguments = [
            "-AppleLanguages", "(\(variant.language))",
            "-AppleLocale", locales[variant.language] ?? "en_US",
        ]
        if variant.largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        return app
    }

    @MainActor
    private func wait(_ element: XCUIElement, selected: Bool, timeout: TimeInterval = 5) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isSelected == %@", NSNumber(value: selected)),
            object: element
        )
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    @MainActor
    private func waitForGone(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// The element whose label is `label`: an identifier on it hides it from
    /// `buttons["…"]`, which matches identifiers.
    @MainActor
    private func labelled(_ label: String, in query: XCUIElementQuery) -> XCUIElement {
        query.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// The board row of the idea titled `title`: its text reads as one
    /// element that starts with the title.
    @MainActor
    private func row(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// Polls `condition` for up to `timeout` seconds.
    @MainActor
    private func eventually(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    @MainActor
    private func snapshot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["FZ_SCREENSHOT_DIR"] {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            XCTAssertNoThrow(try shot.pngRepresentation.write(to: url), url.path)
        }
    }

    // MARK: - The board

    /// Pushed from About: the system's back button closes it, with no "Done"
    /// of its own; the tabs, the sort menu and "Suggest an idea" are there.
    @MainActor
    func testTheBoardIsPushedFromTheHostAndClosesWithBack() {
        let app = launch()
        let suggest = app.buttons["feedzzie.list.newIdea"]
        XCTAssertTrue(suggest.waitForExistence(timeout: 10))
        XCTAssertEqual(suggest.label, "Suggest an idea")
        XCTAssertTrue(app.buttons["feedzzie.list.sort"].exists)
        XCTAssertTrue(app.buttons["feedzzie.list.tab.all"].exists)
        XCTAssertFalse(app.buttons["feedzzie.screen.done"].exists, "no close button of its own")
        XCTAssertFalse(app.buttons["feedzzie.list.filter"].exists, "the filter menu is gone")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(labelled("Suggestions", in: app.buttons).waitForExistence(timeout: 5), "back on About")
    }

    /// "All" is chosen at first, with its number; "Planned" shows only the
    /// planned idea and is then the one selected.
    @MainActor
    func testATabShowsItsStatusOnly() {
        let app = launch()
        let all = app.buttons["feedzzie.list.tab.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        XCTAssertTrue(wait(all, selected: true))
        XCTAssertTrue(eventually { all.label == "All (7)" }, all.label)
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 5))

        let planned = app.buttons["feedzzie.list.tab.planned"]
        XCTAssertEqual(planned.label, "Planned (1)")
        planned.tap()
        XCTAssertTrue(wait(planned, selected: true))
        XCTAssertTrue(row("Lock Screen widget for today", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(waitForGone(row("Dark mode", in: app)))
        XCTAssertFalse(all.isSelected)
    }

    /// Without the server's counts the tabs keep their names, with no number.
    @MainActor
    func testWithoutCountsTheTabsShowNoNumber() {
        let app = launch(environment: ["FZ_DEMO_COUNTS": "off"])
        let all = app.buttons["feedzzie.list.tab.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 5), "the board loaded")
        XCTAssertEqual(all.label, "All")
        XCTAssertEqual(app.buttons["feedzzie.list.tab.planned"].label, "Planned")
    }

    /// The sort menu puts the most recent idea first, then the most voted.
    @MainActor
    func testTheSortMenuOrdersByDate() {
        let app = launch()
        let darkMode = row("Dark mode", in: app)
        let lockWidget = row("Lock Screen widget for today", in: app)
        XCTAssertTrue(darkMode.waitForExistence(timeout: 10))
        XCTAssertTrue(lockWidget.waitForExistence(timeout: 5))
        XCTAssertLessThan(darkMode.frame.minY, lockWidget.frame.minY, "most voted first")

        app.buttons["feedzzie.list.sort"].tap()
        let recent = labelled("Most recent", in: app.buttons)
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        recent.tap()

        XCTAssertTrue(eventually {
            lockWidget.exists && darkMode.exists && lockWidget.frame.minY < darkMode.frame.minY
        }, "most recent first")
    }

    // MARK: - The detail

    /// The detail's vote is a wide button that says its state; a vote cast
    /// there is the board's. "Report" and "Block author" are in the "…" menu.
    @MainActor
    func testTheDetailVotesAndOffersItsActionsInTheMenu() {
        let app = launch()
        let darkMode = row("Dark mode", in: app)
        XCTAssertTrue(darkMode.waitForExistence(timeout: 10))
        darkMode.tap()

        let vote = app.buttons["feedzzie.detail.vote"]
        XCTAssertTrue(vote.waitForExistence(timeout: 5))
        XCTAssertFalse(vote.isSelected)
        XCTAssertEqual(vote.label, "Vote")
        XCTAssertEqual(vote.value as? String, "48 votes")
        vote.tap()
        XCTAssertTrue(wait(vote, selected: true))
        XCTAssertEqual(vote.label, "Remove vote")
        XCTAssertEqual(vote.value as? String, "49 votes")

        XCTAssertFalse(app.buttons["feedzzie.detail.report"].exists, "not under the idea any more")
        app.buttons["feedzzie.detail.moreActions"].tap()
        XCTAssertTrue(labelled("Report", in: app.buttons).waitForExistence(timeout: 5))
        let block = labelled("Block author", in: app.buttons)
        XCTAssertTrue(block.exists)
        block.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), "blocking asks first")
        labelled("Cancel", in: app.alerts.firstMatch.buttons).tap()

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let rowVote = app.buttons.matching(identifier: "feedzzie.voteButton").firstMatch
        XCTAssertTrue(rowVote.waitForExistence(timeout: 5))
        XCTAssertTrue(wait(rowVote, selected: true), "the board shows the vote cast in the detail")
    }

    // MARK: - The sheets

    /// The new-idea sheet says "Cancel" and "Submit". Pulled down, it closes
    /// while empty and stays open once it holds text.
    @MainActor
    func testTheNewIdeaSheetHasWordsAndKeepsItsText() {
        let app = launch()
        let suggest = app.buttons["feedzzie.list.newIdea"]
        XCTAssertTrue(suggest.waitForExistence(timeout: 10))
        suggest.tap()

        let cancel = app.buttons["feedzzie.submit.cancel"]
        let submit = app.buttons["feedzzie.submit.confirm"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        XCTAssertEqual(cancel.label, "Cancel")
        XCTAssertEqual(submit.label, "Submit")
        XCTAssertFalse(submit.isEnabled, "nothing written yet")

        pullSheetDown(app)
        XCTAssertTrue(waitForGone(cancel), "an empty sheet closes when pulled down")

        suggest.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        let title = app.descendants(matching: .any)["feedzzie.submit.title"]
        title.tap()
        title.typeText("A reminder that fits my schedule")
        XCTAssertTrue(submit.isEnabled)
        // A swipe down on the form puts the keyboard away.
        app.descendants(matching: .any)["feedzzie.submit.description"].firstMatch.swipeDown(velocity: .fast)

        pullSheetDown(app)
        XCTAssertFalse(waitForGone(cancel, timeout: 2), "a sheet with text stays open when pulled down")
        XCTAssertTrue(cancel.isHittable, "the sheet is still open")
    }

    /// Presses the sheet's title bar and drags it to the bottom of the screen,
    /// the way a finger pulls a sheet down. XCUITest's quick `swipeDown` does
    /// not close this sheet even when it is empty.
    @MainActor
    private func pullSheetDown(_ app: XCUIApplication) {
        // Let the sheet finish presenting first.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let window = app.windows.firstMatch
        let titleBar = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
        let bottom = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
        titleBar.press(forDuration: 0.2, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    /// Presented modally, the board closes from "Done", not with a swipe down.
    @MainActor
    func testTheModalBoardClosesFromDoneOnly() {
        let app = launch(screen: "sheet")
        let done = app.buttons["feedzzie.screen.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        XCTAssertEqual(done.label, "Done")

        app.navigationBars.firstMatch.swipeDown(velocity: .fast)
        XCTAssertTrue(done.waitForExistence(timeout: 2))
        XCTAssertTrue(done.isHittable, "a swipe down does not close it")

        done.tap()
        XCTAssertTrue(waitForGone(done))
    }

    // MARK: - The contract (0.3.0)

    /// With the SDK's defaults the board asks for the least: the detail has no
    /// comments and no bell, and the board no updates bell.
    @MainActor
    func testWithTheSDKDefaultsNothingOfTheClosedLoopOrTheCommentsShows() {
        let app = launch(environment: ["FZ_DEMO_SDK_DEFAULTS": "1"])
        let darkMode = row("Dark mode", in: app)
        XCTAssertTrue(darkMode.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["feedzzie.list.updates"].exists)
        darkMode.tap()

        XCTAssertTrue(app.buttons["feedzzie.detail.vote"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["feedzzie.detail.subscribeButton"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["feedzzie.comments.composeField"].exists)
    }

    /// What a person does on the board, once each: a sent idea goes on top, a
    /// blocked author's idea leaves the board, and so does a reported idea, here
    /// with the address in an alert (the simulator has no mail account).
    @MainActor
    func testSubmitBlockAndReportStillWork() {
        let app = launch()
        let darkMode = row("Dark mode", in: app)
        XCTAssertTrue(darkMode.waitForExistence(timeout: 10))

        app.buttons["feedzzie.list.newIdea"].tap()
        let title = app.descendants(matching: .any)["feedzzie.submit.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("A reminder that fits my schedule")
        app.buttons["feedzzie.submit.confirm"].tap()
        XCTAssertTrue(waitForGone(title), "the sheet closes")
        XCTAssertTrue(row("A reminder that fits my schedule", in: app).waitForExistence(timeout: 5))

        darkMode.tap()
        app.buttons["feedzzie.detail.moreActions"].tap()
        let block = labelled("Block author", in: app.buttons)
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        block.tap()
        let confirm = labelled("Block", in: app.alerts.firstMatch.buttons)
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(waitForGone(darkMode), "the detail closes and the idea leaves the board")

        let lockWidget = row("Lock Screen widget for today", in: app)
        XCTAssertTrue(lockWidget.waitForExistence(timeout: 5))
        lockWidget.tap()
        app.buttons["feedzzie.detail.moreActions"].tap()
        let report = labelled("Report", in: app.buttons)
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        report.tap()
        let understood = labelled("OK", in: app.alerts.firstMatch.buttons)
        XCTAssertTrue(understood.waitForExistence(timeout: 5))
        understood.tap()
        XCTAssertTrue(waitForGone(lockWidget), "the detail closes and the idea leaves the board")
    }

    /// A board that requires an email, with the SDK left at its defaults: the
    /// form has no email field, the refused idea stays in it, and the alert
    /// shows over the sheet, in words. The console carries the log for the
    /// developer.
    @MainActor
    func testABoardThatRequiresAnEmailRefusesTheIdeaAndKeepsItsText() {
        let app = launch(environment: ["FZ_DEMO_SDK_DEFAULTS": "1", "FZ_DEMO_REQUIRE_EMAIL": "on"])
        let suggest = app.buttons["feedzzie.list.newIdea"]
        XCTAssertTrue(suggest.waitForExistence(timeout: 10))
        suggest.tap()

        let title = app.descendants(matching: .any)["feedzzie.submit.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["feedzzie.submit.email"].exists, "no email field")
        title.tap()
        title.typeText("A reminder that fits my schedule")
        // With no email field the rules sit high in the form: only a long drag
        // reaches the keyboard and puts it away.
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        XCTAssertTrue(waitForGone(app.keyboards.firstMatch), "the keyboard is away")
        let rules = app.switches["feedzzie.submit.rules.accept"]
        XCTAssertTrue(rules.waitForExistence(timeout: 2))
        rules.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let submit = app.buttons["feedzzie.submit.confirm"]
        XCTAssertTrue(eventually { submit.isEnabled }, "the rules are agreed to")
        submit.tap()

        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "the refusal shows over the sheet")
        XCTAssertTrue(alert.staticTexts["An email address is required to submit."].exists)
        snapshot("email-required-alert")
        labelled("OK", in: alert.buttons).tap()
        XCTAssertTrue(waitForGone(alert))

        XCTAssertTrue(app.buttons["feedzzie.submit.cancel"].exists, "the sheet stays open")
        XCTAssertEqual(title.value as? String, "A reminder that fits my schedule", "with what the user wrote")
        snapshot("email-required-form")
    }

    /// A server newer than the SDK leaves out most settings, adds fields, sends
    /// `null` where its columns allow it and answers a review status the SDK has
    /// never seen: the board opens, without numbers on its tabs, its settings
    /// count, and an idea in that status stays "In review".
    @MainActor
    func testTheBoardOpensOnAServerNewerThanTheSDK() {
        let app = launch(environment: ["FZ_DEMO_SERVER": "future", "FZ_DEMO_REVIEW": "on"])
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["feedzzie.list.tab.all"].label, "All")
        app.buttons["feedzzie.list.newIdea"].tap()
        let title = app.descendants(matching: .any)["feedzzie.submit.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("A reminder that fits my schedule")
        app.buttons["feedzzie.submit.confirm"].tap()
        let inReview = app.descendants(matching: .any)["feedzzie.list.pendingRow"]
        XCTAssertTrue(inReview.waitForExistence(timeout: 5))

        // Opened again, the board asks how the review stands.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(labelled("Suggestions", in: app.buttons).waitForExistence(timeout: 5))
        labelled("Suggestions", in: app.buttons).tap()

        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(inReview.waitForExistence(timeout: 5), "the idea stays in review")
        XCTAssertFalse(app.alerts.firstMatch.exists, "no alert")
        // Read when the board is drawn: by now `show_branding: false` has arrived.
        XCTAssertFalse(app.descendants(matching: .any)["feedzzie.branding"].exists, "the server's setting reached the SDK")
    }

    // MARK: - FeedzzieKit 0.3.0: the rules say what the board does

    /// The English rules for a board that reviews each idea before it is
    /// public, and for one that publishes it at once.
    private static let reviewedRules = "Zero tolerance for objectionable content and abusive users: "
        + "nothing offensive, abusive or illegal, and no personal information. We review every idea "
        + "before it's public, remove anything that breaks these rules and block whoever sent it."
    private static let rulesAtOnce = "Zero tolerance for objectionable content and abusive users: "
        + "nothing offensive, abusive or illegal, and no personal information. Your idea is public "
        + "as soon as you send it. We remove anything that breaks these rules and block whoever sent it."

    /// `require_approval` as the demo's `/config` sends it
    /// (`FZ_DEMO_REQUIRE_APPROVAL`); `nil` leaves the field out.
    private static let approvals: [String?] = ["on", "off", nil]

    private static func rules(for approval: String?) -> String {
        approval == "off" ? rulesAtOnce : reviewedRules
    }

    private static func name(of approval: String?) -> String {
        "approval-\(approval ?? "absent")"
    }

    /// The new-idea sheet, with the rules on, on a board whose `/config` sends
    /// `require_approval` as `approval`, and the rules' text in it.
    @MainActor
    private func openRules(_ approval: String?, _ variant: Variant) -> (XCUIApplication, XCUIElement) {
        var environment = ["FZ_DEMO_RULES": "on"]
        environment["FZ_DEMO_REQUIRE_APPROVAL"] = approval
        let app = launch(variant, environment: environment)
        let suggest = app.buttons["feedzzie.list.newIdea"]
        XCTAssertTrue(suggest.waitForExistence(timeout: 10), variant.name)
        suggest.tap()
        XCTAssertTrue(app.buttons["feedzzie.submit.cancel"].waitForExistence(timeout: 5), variant.name)
        // The form draws only the rows on the screen: at the largest text size
        // the rules are below it until the form scrolls.
        let rules = app.descendants(matching: .any)["feedzzie.submit.rules"].firstMatch
        for _ in 0..<6 where !rules.waitForExistence(timeout: 1) {
            drag(app, from: 0.75, to: 0.25)
        }
        XCTAssertTrue(rules.waitForExistence(timeout: 5), "\(Self.name(of: approval)) \(variant.name)")
        return (app, rules)
    }

    /// The sheet's rules say what the board does: every idea reviewed before
    /// it is public with `require_approval` on, public as soon as it is sent
    /// with it off, and reviewed, as in 0.3.0, from a server that does not send
    /// it. Each asks to agree. With the rules off the sheet has none, whatever
    /// the board says.
    @MainActor
    func testTheRulesSayWhatTheBoardDoes() {
        for approval in Self.approvals {
            let (app, rules) = openRules(approval, Variant(language: "en", appearance: "light"))
            XCTAssertEqual(rules.label, Self.rules(for: approval), Self.name(of: approval))
            XCTAssertTrue(app.switches["feedzzie.submit.rules.accept"].exists, "\(Self.name(of: approval)): asked to agree")
            app.terminate()
        }
        for approval in ["on", "off"] {
            let app = launch(environment: ["FZ_DEMO_REQUIRE_APPROVAL": approval])
            let suggest = app.buttons["feedzzie.list.newIdea"]
            XCTAssertTrue(suggest.waitForExistence(timeout: 10), approval)
            suggest.tap()
            XCTAssertTrue(app.descendants(matching: .any)["feedzzie.submit.title"].waitForExistence(timeout: 5), approval)
            XCTAssertFalse(app.descendants(matching: .any)["feedzzie.submit.rules"].exists, "rules off, approval \(approval)")
            app.terminate()
        }
    }

    /// Saves the new-idea sheet with its rules for each `require_approval`, in
    /// English light and dark at the default and the largest text size, and in
    /// Spanish: the whole of the rules on the screen, in two shots when at the
    /// largest size they do not fit under the sheet's bar.
    @MainActor
    func testRulesScreenshots() {
        let variants = [
            Variant(language: "en", appearance: "light"),
            Variant(language: "en", appearance: "dark"),
            Variant(language: "en", appearance: "light", largeText: true),
            Variant(language: "en", appearance: "dark", largeText: true),
            Variant(language: "es", appearance: "light"),
        ]
        for approval in Self.approvals {
            for variant in variants {
                captureRules(approval, variant)
            }
        }
    }

    @MainActor
    private func captureRules(_ approval: String?, _ variant: Variant) {
        let (app, rules) = openRules(approval, variant)
        let name = "rules-\(Self.name(of: approval))-\(variant.name)"
        if variant.language == "en" {
            XCTAssertEqual(rules.label, Self.rules(for: approval), name)
        } else {
            XCTAssertTrue(rules.label.hasPrefix("Tolerancia cero"), "\(name): \(rules.label)")
        }
        // The rules end the form: at its end, their last line and the switch
        // show above the bottom of the screen.
        for _ in 0..<(variant.largeText ? 5 : 2) {
            drag(app, from: 0.75, to: 0.25)
        }
        settle(1)
        let window = app.windows.firstMatch.frame
        let accept = app.switches["feedzzie.submit.rules.accept"]
        XCTAssertTrue(accept.exists, "\(name): the switch is there")
        XCTAssertLessThanOrEqual(accept.frame.maxY, window.maxY, "\(name): the switch shows")
        XCTAssertLessThanOrEqual(rules.frame.maxY, window.maxY, "\(name): the rules' last line shows")
        snapshot(name)
        // When their first line is under the sheet's bar (at the largest text
        // size they are taller than the screen), a second shot from it. A drag
        // scrolls a little less than its length, so it goes again until the
        // first line shows.
        let barBottom = app.buttons["feedzzie.submit.cancel"].frame.maxY + 8
        if rules.frame.minY < barBottom {
            for _ in 0..<4 where rules.frame.minY < barBottom {
                let hidden = barBottom - rules.frame.minY
                drag(app, from: 0.25, to: min(0.9, 0.25 + (hidden + 40) / window.height))
                settle(1)
            }
            XCTAssertGreaterThanOrEqual(rules.frame.minY, barBottom, "\(name): the rules' first line shows")
            snapshot("\(name)-top")
        }
        app.terminate()
    }

    // MARK: - My ideas (0.3.0)

    /// The row of "My ideas" whose title is `title`: its texts read as one
    /// element that starts with the title.
    @MainActor
    private func myIdeasRow(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: "feedzzie.myIdeas.row")
            .matching(NSPredicate(format: "label BEGINSWITH %@", title))
            .firstMatch
    }

    /// The labels of the rows "My ideas" shows, for a failure to say what the
    /// screen had instead of the row it waited for.
    @MainActor
    private func myIdeasRowsShown(in app: XCUIApplication) -> String {
        let rows = app.descendants(matching: .any).matching(identifier: "feedzzie.myIdeas.row")
        return "rows shown: \(rows.allElementsBoundByIndex.map(\.label))"
    }

    /// Taps the person button in the board's bar and waits for "My ideas".
    @MainActor
    private func openMyIdeas(_ app: XCUIApplication, _ name: String = "") {
        let open = app.buttons["feedzzie.list.myIdeas"]
        XCTAssertTrue(open.waitForExistence(timeout: 10), name)
        open.tap()
        XCTAssertTrue(app.descendants(matching: .any)["feedzzie.myIdeas.intro"].waitForExistence(timeout: 5), name)
    }

    /// From the board's bar, "My ideas" lists the three ideas a device
    /// upgraded from 0.3.0 kept, newest first, each as the design says it:
    /// sent today and in review; published with 58 votes, open; not published,
    /// because the team decided not to put it on the board. Back returns to
    /// the board, with no alert on the way.
    @MainActor
    func testMyIdeasShowsEachStateFromTheBoard() {
        let app = launch(environment: ["FZ_DEMO_MY_IDEAS": "mixed"])
        let open = app.buttons["feedzzie.list.myIdeas"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        XCTAssertEqual(open.label, "My ideas")
        openMyIdeas(app)

        let review = myIdeasRow("A reminder that fits my schedule", in: app)
        let published = myIdeasRow("Templates to start faster", in: app)
        let rejected = myIdeasRow("An idea with personal data", in: app)
        XCTAssertTrue(
            published.waitForExistence(timeout: 5),
            "the public idea kept without a title shows with the board's; \(myIdeasRowsShown(in: app))"
        )
        XCTAssertTrue(eventually { rejected.label.contains("Not published") }, rejected.label)
        XCTAssertTrue(review.label.contains("Sent today"), review.label)
        XCTAssertTrue(review.label.contains("In review"), review.label)
        XCTAssertTrue(published.label.contains("Published · 58 votes"), published.label)
        XCTAssertTrue(published.label.contains("Open"), published.label)
        XCTAssertTrue(rejected.label.contains("we decided not to put it on the board"), rejected.label)
        let rows = app.descendants(matching: .any).matching(identifier: "feedzzie.myIdeas.row")
        XCTAssertEqual(rows.count, 3)
        XCTAssertLessThan(review.frame.minY, published.frame.minY, "newest first")
        XCTAssertLessThan(published.frame.minY, rejected.frame.minY, "newest first")
        XCTAssertFalse(app.descendants(matching: .any)["feedzzie.myIdeas.empty"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["feedzzie.list.newIdea"].waitForExistence(timeout: 5), "back on the board")
        XCTAssertTrue(app.descendants(matching: .any)["feedzzie.list.pendingRow"].exists, "the idea in review is still on the board")
    }

    /// With nothing sent, "My ideas" says so; an idea sent from the board
    /// then shows there in review, as it does on the board.
    @MainActor
    func testMyIdeasIsEmptyUntilAnIdeaIsSent() {
        let app = launch(environment: ["FZ_DEMO_REVIEW": "on"])
        openMyIdeas(app)
        let empty = app.descendants(matching: .any)["feedzzie.myIdeas.empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        XCTAssertTrue(empty.label.contains("No ideas yet"), empty.label)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "feedzzie.myIdeas.row").count, 0)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let suggest = app.buttons["feedzzie.list.newIdea"]
        XCTAssertTrue(suggest.waitForExistence(timeout: 5))
        suggest.tap()
        let title = app.descendants(matching: .any)["feedzzie.submit.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("A reminder that fits my schedule")
        app.buttons["feedzzie.submit.confirm"].tap()
        XCTAssertTrue(waitForGone(title), "the sheet closes")
        XCTAssertTrue(app.descendants(matching: .any)["feedzzie.list.pendingRow"].waitForExistence(timeout: 5),
                      "the board shows it In review, as in 0.3.0")

        openMyIdeas(app)
        let sent = myIdeasRow("A reminder that fits my schedule", in: app)
        XCTAssertTrue(sent.waitForExistence(timeout: 5))
        XCTAssertTrue(sent.label.contains("Sent today"), sent.label)
        XCTAssertTrue(sent.label.contains("In review"), sent.label)
        XCTAssertFalse(empty.exists)
    }

    /// "My ideas" in Spanish (the design's language) and English, light and
    /// dark, at the default text size and at AX5 (its top and its end), and
    /// empty; plus the board's bar with its entry, under the Hazlo app's
    /// titles. Each name carries the iOS version, so one run on two
    /// simulators keeps both.
    @MainActor
    func testMyIdeasScreenshots() {
        let os = "ios" + UIDevice.current.systemVersion
        let variants = [
            Variant(language: "es", appearance: "light"),
            Variant(language: "es", appearance: "dark"),
            Variant(language: "en", appearance: "light"),
            Variant(language: "en", appearance: "dark"),
            Variant(language: "es", appearance: "light", largeText: true),
            Variant(language: "es", appearance: "dark", largeText: true),
        ]
        for variant in variants {
            let spanish = variant.language == "es"
            let app = launch(variant, environment: [
                "FZ_DEMO_MY_IDEAS": "mixed",
                "FZ_DEMO_BRANDING": "off",
                "FZ_DEMO_BOARD_TITLE": spanish ? "Sugerencias y roadmap" : "Ideas & Roadmap",
            ])
            XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), variant.name)
            settle(1)
            snapshot("myideas-board-\(os)-\(variant.name)")
            openMyIdeas(app, variant.name)
            let rejected = myIdeasRow(spanish ? "Una idea con datos personales" : "An idea with personal data", in: app)
            let notPublished = spanish ? "No publicada" : "Not published"
            // Reading the label of a row not drawn yet fails the test at once,
            // so `eventually` waits only once the row is there.
            XCTAssertTrue(rejected.waitForExistence(timeout: 5), "\(variant.name): \(myIdeasRowsShown(in: app))")
            XCTAssertTrue(eventually { rejected.label.contains(notPublished) }, "\(variant.name): \(rejected.label)")
            settle(1)
            snapshot("myideas-\(os)-\(variant.name)")
            if variant.largeText {
                scrollToEnd(app, showing: rejected)
                snapshot("myideas-\(os)-\(variant.name)-end")
            }
            app.terminate()
        }
        for variant in [
            Variant(language: "es", appearance: "light"),
            Variant(language: "es", appearance: "dark"),
            Variant(language: "es", appearance: "dark", largeText: true),
        ] {
            let app = launch(variant, environment: ["FZ_DEMO_BRANDING": "off"])
            openMyIdeas(app, variant.name)
            let empty = app.descendants(matching: .any)["feedzzie.myIdeas.empty"]
            XCTAssertTrue(empty.waitForExistence(timeout: 5), variant.name)
            settle(1)
            snapshot("myideas-empty-\(os)-\(variant.name)")
            if variant.largeText {
                scrollToEnd(app, showing: empty)
                snapshot("myideas-empty-\(os)-\(variant.name)-end")
            }
            app.terminate()
        }
    }

    /// Swipes up, a few times at most, until `element` ends above the bottom
    /// of the window, so a screenshot shows the end of a long screen.
    @MainActor
    private func scrollToEnd(_ app: XCUIApplication, showing element: XCUIElement) {
        let bottom = app.windows.firstMatch.frame.maxY
        for _ in 0..<6 where element.frame.maxY > bottom - 8 {
            app.swipeUp()
            settle(0.8)
        }
        XCTAssertLessThanOrEqual(element.frame.maxY, bottom, "the end is on screen")
        settle(0.5)
    }

    // MARK: - The board's anonymous switches (0.3.2)

    private let votesOff = ["FZ_DEMO_ALLOW_VOTES": "off"]
    private let submissionsOff = ["FZ_DEMO_ALLOW_SUBMISSIONS": "off"]
    private let emptyTitle = "No ideas yet"
    private let emptyInvitation = "Be the first to share what we should build next."
    private let anonymousIdeasRefusal = "Anonymous ideas are turned off on this board"

    @MainActor
    private func plus(in app: XCUIApplication) -> XCUIElement {
        app.buttons["feedzzie.list.newIdea"]
    }

    @MainActor
    private func rowVotes(in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(identifier: "feedzzie.voteButton")
    }

    @MainActor
    private func rowCounts(in app: XCUIApplication) -> XCUIElementQuery {
        app.staticTexts.matching(identifier: "feedzzie.voteCount")
    }

    @MainActor
    private func emptyBoard(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["feedzzie.list.empty"]
    }

    @MainActor
    private func newIdeaForm(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["feedzzie.submit.title"]
    }

    /// Fails unless the vote is not a control in the rows or the detail: each
    /// shows "Dark mode"'s number as text, and nothing with their identifiers
    /// is a button.
    @MainActor
    private func assertTheVoteIsReadOnly(_ app: XCUIApplication, _ context: String) {
        let count = rowCounts(in: app).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 10), "\(context): the row's count")
        XCTAssertEqual(count.label, "48 votes", context)
        XCTAssertEqual(rowVotes(in: app).count, 0, "\(context): no vote in a row")
        XCTAssertEqual(app.buttons.matching(identifier: "feedzzie.voteCount").count, 0, "\(context): no button to announce")

        // A tap on the number is a tap on the row, and sends no vote.
        count.tap()
        let line = app.staticTexts["feedzzie.detail.voteCount"]
        XCTAssertTrue(line.waitForExistence(timeout: 5), "\(context): the detail's line")
        XCTAssertEqual(line.label, "48 votes", context)
        XCTAssertFalse(app.buttons["feedzzie.detail.vote"].exists, "\(context): no vote in the detail")
        XCTAssertFalse(app.buttons["feedzzie.detail.voteCount"].exists, "\(context): no button to announce")
        XCTAssertFalse(app.alerts.firstMatch.exists, "\(context): nothing was refused")
    }

    /// Submissions off: no "+", no invitation on the empty board, and the vote
    /// stays. Votes work as ever.
    @MainActor
    func testWithSubmissionsOffTheBoardHasNoPlusAndStillVotes() {
        let app = launch(environment: submissionsOff)
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(waitForGone(plus(in: app), timeout: 10), "no + once /config answers")
        XCTAssertEqual(rowCounts(in: app).count, 0, "the vote stays a control")
        let vote = rowVotes(in: app).firstMatch
        XCTAssertTrue(vote.exists)
        vote.tap()
        XCTAssertTrue(wait(vote, selected: true), "a vote is still cast")
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    /// With no "+" the list ends with no room for it: at its end the footer
    /// sits lower than on the board that has one, by at least the "+"'s height.
    @MainActor
    func testWithSubmissionsOffTheListLeavesNoRoomForThePlus() {
        // Long enough to scroll on any device.
        let variant = Variant(language: "en", appearance: "light", largeText: true)
        var app = launch(variant)
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(plus(in: app).exists)
        scrollToTheEnd(app, until: branding(in: app))
        XCTAssertTrue(branding(in: app).exists, "the end of the board with the +")
        let withPlus = branding(in: app).frame.maxY
        app.terminate()

        app = launch(variant, environment: submissionsOff)
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(waitForGone(plus(in: app), timeout: 10))
        scrollToTheEnd(app, until: branding(in: app))
        XCTAssertTrue(branding(in: app).exists, "the end of the board with no +")
        let withoutPlus = branding(in: app).frame.maxY
        XCTAssertGreaterThanOrEqual(withoutPlus - withPlus, 44, "with the + \(withPlus), without \(withoutPlus)")
        assertTheListReachesTheBottomEdge(app, "the board with no +")
    }

    /// The empty board keeps its title and stops asking for the first idea,
    /// which it could no longer take.
    @MainActor
    func testWithSubmissionsOffTheEmptyBoardKeepsItsTitleAndDropsItsInvitation() {
        let app = launch(environment: submissionsOff.merging(["FZ_DEMO_IDEAS": "0"]) { $1 })
        let empty = emptyBoard(in: app)
        XCTAssertTrue(empty.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForGone(plus(in: app), timeout: 10))
        XCTAssertTrue(eventually { !empty.label.contains(emptyInvitation) }, empty.label)
        XCTAssertTrue(empty.label.contains(emptyTitle), empty.label)
    }

    /// Votes off: the number stays as text in the rows and the detail, and the
    /// "+" stays.
    @MainActor
    func testWithVotesOffTheVoteIsANumberInTheRowsAndTheDetail() {
        let app = launch(environment: votesOff)
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(plus(in: app).exists, "the + stays")
        assertTheVoteIsReadOnly(app, "votes off")
    }

    /// Both off: neither the "+" nor the vote, and the board still reads.
    @MainActor
    func testWithBothOffNeitherThePlusNorTheVoteShows() {
        let app = launch(environment: votesOff.merging(submissionsOff) { $1 })
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(waitForGone(plus(in: app), timeout: 10), "no + once /config answers")
        assertTheVoteIsReadOnly(app, "both off")
    }

    /// When `/config` answers votes off, the vote turns into its number in the
    /// same slot and the title beside it stays where it was, at the default
    /// and the largest text size.
    @MainActor
    func testTheTextColumnDoesNotMoveWhenConfigAnswers() {
        let variants = [
            Variant(language: "en", appearance: "light"),
            Variant(language: "en", appearance: "light", largeText: true),
        ]
        for variant in variants {
            let app = launch(variant, environment: votesOff.merging(["FZ_DEMO_SLOW_CONFIG": "8"]) { $1 })
            let vote = rowVotes(in: app).firstMatch
            XCTAssertTrue(vote.waitForExistence(timeout: 7), "\(variant.name): the vote, before /config answers")
            let title = labelled("Dark mode", in: app.staticTexts)
            XCTAssertTrue(title.waitForExistence(timeout: 1), variant.name)
            settle(0.5)
            let titleBefore = title.frame
            let voteBefore = vote.frame

            let count = rowCounts(in: app).firstMatch
            XCTAssertTrue(count.waitForExistence(timeout: 15), "\(variant.name): the count, once /config answers")
            XCTAssertTrue(
                isSameFrame(title.frame, titleBefore),
                "\(variant.name): the title moved from \(titleBefore) to \(title.frame)"
            )
            // The count's accessibility frame is only as big as its symbol and
            // number; the title above says the slot held.
            XCTAssertTrue(voteBefore.contains(count.frame), "\(variant.name): \(count.frame) is not in the slot \(voteBefore)")
            app.terminate()
        }
    }

    /// Whether two frames are the same, within half a point of rounding.
    private func isSameFrame(_ first: CGRect, _ second: CGRect) -> Bool {
        abs(first.minX - second.minX) <= 0.5 && abs(first.minY - second.minY) <= 0.5
            && abs(first.width - second.width) <= 0.5 && abs(first.height - second.height) <= 0.5
    }

    /// Everything shows as it does today: the "+", the vote in the rows and the
    /// detail, the empty board's invitation, and the form a deep link opens.
    @MainActor
    private func assertEverythingShows(environment: [String: String], _ context: String) {
        var app = launch(environment: environment)
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), "\(context): the ideas load")
        // Time for `/config` to answer, or to fail after its one more try.
        settle(3)
        XCTAssertTrue(plus(in: app).isHittable, "\(context): the +")
        XCTAssertTrue(rowVotes(in: app).firstMatch.exists, "\(context): the row's vote")
        XCTAssertEqual(rowCounts(in: app).count, 0, context)
        labelled("Dark mode", in: app.staticTexts).tap()
        XCTAssertTrue(app.buttons["feedzzie.detail.vote"].waitForExistence(timeout: 5), "\(context): the detail's vote")
        XCTAssertFalse(app.staticTexts["feedzzie.detail.voteCount"].exists, context)
        app.terminate()

        app = launch(environment: environment.merging(["FZ_DEMO_IDEAS": "0"]) { $1 })
        let empty = emptyBoard(in: app)
        XCTAssertTrue(empty.waitForExistence(timeout: 10), context)
        settle(3)
        XCTAssertTrue(empty.label.contains(emptyInvitation), "\(context): \(empty.label)")
        XCTAssertTrue(plus(in: app).exists, "\(context): the + on the empty board")
        app.terminate()

        app = launch(screen: "submit", environment: environment)
        XCTAssertTrue(newIdeaForm(in: app).waitForExistence(timeout: 10), "\(context): the deep link's form")
        app.terminate()
    }

    @MainActor
    func testByDefaultEverythingShows() {
        assertEverythingShows(environment: [:], "default")
    }

    /// With `/config` down nothing hides, whatever the board would have said,
    /// while the ideas still load.
    @MainActor
    func testWithConfigDownEverythingShows() {
        let down = votesOff.merging(submissionsOff) { $1 }.merging(["FZ_DEMO_CONFIG": "down"]) { $1 }
        assertEverythingShows(environment: down, "/config down")
    }

    /// A deep link that arrives once `/config` has said submissions are off
    /// opens the board, with no form and no "+".
    @MainActor
    func testADeepLinkDoesNotOpenTheFormOnceConfigSaidOff() {
        let app = launch(screen: "deep-link", environment: submissionsOff)
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(waitForGone(plus(in: app), timeout: 10), "/config said off")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let link = labelled("New idea", in: app.buttons)
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()

        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), "the board opens")
        XCTAssertFalse(newIdeaForm(in: app).waitForExistence(timeout: 3), "the form does not")
        XCTAssertFalse(plus(in: app).exists)
    }

    /// The same deep link on a board that takes ideas opens the form.
    @MainActor
    func testADeepLinkOpensTheFormWhenConfigSaidOn() {
        let app = launch(screen: "deep-link")
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10))
        settle(1)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let link = labelled("New idea", in: app.buttons)
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()

        XCTAssertTrue(newIdeaForm(in: app).waitForExistence(timeout: 10), "the form opens")
    }

    /// A form open before `/config` says off stays open with what the person
    /// wrote, and the server's refusal goes through the form's alert. Only once
    /// it closes does the board show it has no "+".
    @MainActor
    func testAFormOpenWhenConfigSaysOffStaysOpenWithWhatThePersonWrote() {
        let slowConfig: TimeInterval = 8
        let launched = Date()
        let app = launch(screen: "submit", environment: submissionsOff.merging(["FZ_DEMO_SLOW_CONFIG": "\(slowConfig)"]) { $1 })
        let title = newIdeaForm(in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 7), "the form opens before /config answers")
        title.tap()
        let text = "A reminder that fits my schedule"
        title.typeText(text)

        let answered = launched.addingTimeInterval(slowConfig + 1).timeIntervalSinceNow
        if answered > 0 { settle(answered) }
        let cancel = app.buttons["feedzzie.submit.cancel"]
        XCTAssertTrue(cancel.isHittable, "the form stays open")
        XCTAssertEqual(title.value as? String, text, "with what the person wrote")

        app.buttons["feedzzie.submit.confirm"].tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "the refusal shows over the form")
        XCTAssertTrue(alert.staticTexts[anonymousIdeasRefusal].exists, alert.debugDescription)
        snapshot("interruptores-rechazo-403")
        labelled("OK", in: alert.buttons).tap()
        XCTAssertTrue(waitForGone(alert))
        XCTAssertTrue(cancel.isHittable, "the form stays open after the refusal")
        XCTAssertEqual(title.value as? String, text, "with what the person wrote")

        cancel.tap()
        let discard = labelled("Discard", in: app.alerts.firstMatch.buttons)
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.tap()
        XCTAssertTrue(waitForGone(cancel), "the form closes")
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(plus(in: app).exists, "and the board has no +")
    }

    /// Each state in light, dark and at the largest text size, with where the
    /// count sits on the screenshots, and the default board to compare.
    @MainActor
    func testAnonymousAccessScreenshots() {
        let variants = [
            Variant(language: "en", appearance: "light"),
            Variant(language: "en", appearance: "dark"),
            Variant(language: "en", appearance: "light", largeText: true),
            Variant(language: "en", appearance: "dark", largeText: true),
        ]
        for variant in variants {
            let name = variant.name
            var app = launch(variant)
            XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), name)
            settle(1)
            snapshot("interruptores-tablero-por-defecto-\(name)")
            app.terminate()

            app = launch(variant, environment: submissionsOff)
            XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), name)
            XCTAssertTrue(waitForGone(plus(in: app), timeout: 10), name)
            settle(1)
            snapshot("interruptores-tablero-sin-mas-\(name)")
            app.terminate()

            app = launch(variant, environment: votesOff)
            captureReadOnlyCount(app, prefix: "interruptores", name)
            app.terminate()

            app = launch(variant, environment: submissionsOff.merging(["FZ_DEMO_IDEAS": "0"]) { $1 })
            XCTAssertTrue(emptyBoard(in: app).waitForExistence(timeout: 10), name)
            XCTAssertTrue(waitForGone(plus(in: app), timeout: 10), name)
            settle(1)
            snapshot("interruptores-vacio-sin-mas-\(name)")
            app.terminate()
        }
    }

    /// The count on the demo's themes, light and dark, each at the board and
    /// the detail. A run under Increase Contrast shows it there too.
    @MainActor
    func testReadOnlyCountThemeScreenshots() {
        for theme in ["custom", "hazlo-ocean"] {
            for appearance in ["light", "dark"] {
                let variant = Variant(language: "en", appearance: appearance)
                let app = launch(variant, environment: votesOff.merging(["FZ_DEMO_THEME": theme]) { $1 })
                captureReadOnlyCount(app, prefix: "interruptores-tema-\(theme)", variant.name)
                app.terminate()
            }
        }
    }

    /// The board with votes off and that idea's detail, each with where the
    /// count sits on the screenshot.
    @MainActor
    private func captureReadOnlyCount(_ app: XCUIApplication, prefix: String, _ name: String) {
        let count = rowCounts(in: app).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 10), name)
        settle(1)
        snapshot("\(prefix)-tablero-sin-voto-\(name)")
        saveFrame(of: count, as: "\(prefix)-tablero-sin-voto-\(name)")

        labelled("Dark mode", in: app.staticTexts).tap()
        let line = app.staticTexts["feedzzie.detail.voteCount"]
        XCTAssertTrue(line.waitForExistence(timeout: 5), name)
        settle(1)
        // At the largest text size the header is taller than the room above the
        // composer, and the line starts under it.
        let room = app.windows.firstMatch.frame.maxY * 0.7
        for _ in 0..<8 where line.frame.maxY > room {
            drag(app, from: 0.7, to: 0.45)
            settle(0.5)
        }
        XCTAssertLessThanOrEqual(line.frame.maxY, room, "\(name): the line is on screen")
        snapshot("\(prefix)-detalle-sin-voto-\(name)")
        saveFrame(of: line, as: "\(prefix)-detalle-sin-voto-\(name)")
    }

    // MARK: - Screenshots

    @MainActor
    func testScreenshots() {
        let variants = [
            Variant(language: "en", appearance: "light"),
            Variant(language: "en", appearance: "dark"),
            Variant(language: "es", appearance: "light"),
            Variant(language: "es", appearance: "dark"),
        ]
        for variant in variants {
            captureBoardAndDetail(variant)
            captureSheet(variant)
        }
        captureBoardAndDetail(Variant(language: "en", appearance: "light", largeText: true))
    }

    /// The board with the vote on "Dark mode" cast, then that idea's detail
    /// with its "…" menu open.
    @MainActor
    private func captureBoardAndDetail(_ variant: Variant) {
        let app = launch(variant, environment: ["FZ_DEMO_VOTED": "idea-dark-mode"])
        let darkMode = row("Dark mode", in: app)
        XCTAssertTrue(darkMode.waitForExistence(timeout: 10), variant.name)
        _ = wait(app.buttons.matching(identifier: "feedzzie.voteButton").firstMatch, selected: true)
        snapshot("board-\(variant.name)")

        // Its title: at AX5 the row is taller than the screen and its middle
        // lies under the bottom bar, which takes the tap.
        labelled("Dark mode", in: app.staticTexts).tap()
        let vote = app.buttons["feedzzie.detail.vote"]
        XCTAssertTrue(vote.waitForExistence(timeout: 5), variant.name)
        snapshot("detail-\(variant.name)")
        app.buttons["feedzzie.detail.moreActions"].tap()
        let report = variant.language == "es" ? "Reportar" : "Report"
        XCTAssertTrue(labelled(report, in: app.buttons).waitForExistence(timeout: 5), variant.name)
        snapshot("detail-menu-\(variant.name)")
        app.terminate()
    }

    /// FeedzzieKit 0.2.1: the board pushed and in a sheet, in Spanish and
    /// German, light and dark, at the default text size and at AX5, with the
    /// Hazlo app's Ocean accent and no vote cast, so every vote sits on the
    /// quiet fill. At AX5 "Suggest an idea" stays small (since 0.2.2 the
    /// round "+") instead of covering a quarter of the screen.
    @MainActor
    func testBoardOnTheScreenAndInASheetScreenshots() {
        for language in ["es", "de"] {
            for appearance in ["light", "dark"] {
                for largeText in [false, true] {
                    for screen in ["list", "sheet"] {
                        captureBoard(Variant(language: language, appearance: appearance, largeText: largeText), screen: screen)
                    }
                }
            }
        }
    }

    @MainActor
    private func captureBoard(_ variant: Variant, screen: String) {
        let place = screen == "sheet" ? "sheet" : "screen"
        let app = launch(screen: screen, variant, environment: ["FZ_DEMO_THEME": "hazlo-ocean"])
        let suggest = app.buttons["feedzzie.list.newIdea"]
        XCTAssertTrue(suggest.waitForExistence(timeout: 10), variant.name)
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 5), "\(variant.name) loaded")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        snapshot("board-\(variant.name)-\(place)")
        if variant.largeText {
            let window = app.windows.firstMatch.frame
            XCTAssertLessThan(suggest.frame.height, window.height / 10, "\(variant.name) \(place): small")
        }
        app.terminate()
    }

    /// The new-idea sheet with an idea written and the board rules agreed to,
    /// so "Submit" shows ready.
    @MainActor
    private func captureSheet(_ variant: Variant) {
        let app = launch(variant, environment: ["FZ_DEMO_RULES": "on"])
        let suggest = app.buttons["feedzzie.list.newIdea"]
        XCTAssertTrue(suggest.waitForExistence(timeout: 10), variant.name)
        suggest.tap()
        let title = app.descendants(matching: .any)["feedzzie.submit.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), variant.name)
        title.tap()
        title.typeText(variant.language == "es" ? "Recordatorio que se adapte a mi horario" : "A reminder that fits my schedule")
        // A swipe down on the form puts the keyboard away and leaves the
        // sheet, which holds text, open.
        app.descendants(matching: .any)["feedzzie.submit.rules"].firstMatch.swipeDown(velocity: .fast)
        XCTAssertTrue(app.buttons["feedzzie.submit.cancel"].waitForExistence(timeout: 2), variant.name)
        let rules = app.switches["feedzzie.submit.rules.accept"]
        XCTAssertTrue(rules.waitForExistence(timeout: 2), variant.name)
        rules.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(eventually { app.buttons["feedzzie.submit.confirm"].isEnabled }, variant.name)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        snapshot("sheet-\(variant.name)")
        app.terminate()
    }

    // MARK: - FeedzzieKit 0.2.2: the board like Journal

    /// "Suggest an idea" is a round "+" of at least 44 pt at the bottom
    /// trailing corner, and the board leaves room for it after its last row.
    @MainActor
    func testSuggestAnIdeaIsARoundButtonInTheBottomTrailingCorner() {
        let app = launch()
        let suggest = app.buttons["feedzzie.list.newIdea"]
        XCTAssertTrue(suggest.waitForExistence(timeout: 10))
        XCTAssertEqual(suggest.label, "Suggest an idea")
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 5))
        let window = app.windows.firstMatch.frame
        let plus = suggest.frame
        XCTAssertGreaterThanOrEqual(plus.width, 44, "\(plus)")
        XCTAssertGreaterThanOrEqual(plus.height, 44, "\(plus)")
        XCTAssertEqual(plus.width, plus.height, accuracy: 2, "round: \(plus)")
        XCTAssertLessThan(plus.width, window.width / 4, "not the wide button: \(plus)")
        XCTAssertLessThan(window.maxX - plus.maxX, 40, "at the trailing edge: \(plus)")
        XCTAssertLessThan(window.maxY - plus.maxY, 120, "at the bottom: \(plus)")

        for _ in 0..<3 { app.swipeUp(velocity: .fast) }
        settle(1.5)
        let last = row("Offline mode", in: app)
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(last.frame.maxY, suggest.frame.minY + 1, "the last row ends above the +: \(last.frame)")
    }

    /// The title is the bar's, never a heading of the board's own, and the
    /// status tabs stay fixed under the bar while the rows scroll, still to be
    /// tapped. Since 0.2.4 the title is inline, so the bar keeps its height
    /// (until 0.2.3 the large title shrank into it and the tabs rose with it).
    @MainActor
    func testTheTitleStaysInTheBarAndTheTabsStayFixed() {
        let app = launch(environment: ["FZ_DEMO_BOARD_TITLE": "Suggestions and roadmap"])
        let all = app.buttons["feedzzie.list.tab.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 5))
        let bar = app.navigationBars["Suggestions and roadmap"]
        XCTAssertTrue(bar.exists, "the bar carries the title")
        XCTAssertFalse(app.descendants(matching: .any)["feedzzie.titleHeading"].exists, "no heading of its own")
        settle(0.5)
        let barAtTop = bar.frame
        let fixedTop = all.frame.minY
        XCTAssertGreaterThanOrEqual(fixedTop, barAtTop.maxY - 1, "under the bar, not behind it")

        drag(app, from: 0.72, to: 0.38)
        settle(1)
        XCTAssertEqual(bar.frame.height, barAtTop.height, accuracy: 1, "the bar kept its height: \(barAtTop) → \(bar.frame)")
        XCTAssertEqual(all.frame.minY, fixedTop, accuracy: 1, "fixed while the rows scroll")

        drag(app, from: 0.72, to: 0.45)
        settle(1)
        XCTAssertEqual(all.frame.minY, fixedTop, accuracy: 1, "fixed while the rows scroll")
        // With rows under it, a touch where the tab is on screen reaches the
        // tab, not the row under it: no idea opens, and the tab is chosen.
        // (XCUITest's `isHittable` answers `false` here, and its `tap()`
        // scrolls the list first: its accessibility hit test finds the row,
        // though the touch reaches the tab.)
        let planned = app.buttons["feedzzie.list.tab.planned"]
        planned.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(wait(planned, selected: true), "the tab took the touch")
        XCTAssertFalse(app.buttons["feedzzie.detail.vote"].exists, "no idea opened under it")
        XCTAssertTrue(row("Lock Screen widget for today", in: app).waitForExistence(timeout: 5))
    }

    /// Coming back to the board after the new-idea sheet closes, from
    /// "Cancel" and pulled down, the app is still open and the tabs on glass
    /// and the "+" are there and work: in the Hazlo app SwiftUI's glass on a
    /// row of pills closed the app on that path.
    @MainActor
    func testTheBoardComesBackWholeAfterTheNewIdeaSheet() {
        let app = launch()
        let suggest = app.buttons["feedzzie.list.newIdea"]
        let planned = app.buttons["feedzzie.list.tab.planned"]
        XCTAssertTrue(suggest.waitForExistence(timeout: 10))
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 5))
        for round in ["Cancel", "pulled down"] {
            suggest.tap()
            let cancel = app.buttons["feedzzie.submit.cancel"]
            XCTAssertTrue(cancel.waitForExistence(timeout: 5), round)
            if round == "Cancel" {
                cancel.tap()
            } else {
                pullSheetDown(app)
            }
            XCTAssertTrue(waitForGone(cancel), round)
            settle(1)
            XCTAssertEqual(app.state, .runningForeground, "\(round): the app is still open")
            XCTAssertTrue(planned.waitForExistence(timeout: 5), round)
            XCTAssertTrue(planned.isHittable, round)
            XCTAssertTrue(suggest.isHittable, round)
        }
        planned.tap()
        XCTAssertTrue(wait(planned, selected: true))
        XCTAssertTrue(row("Lock Screen widget for today", in: app).waitForExistence(timeout: 5))
    }

    // MARK: - FeedzzieKit 0.2.2: a lost connection

    /// The connection lost on the board's first load (-1005, as on coming
    /// back from the background): the SDK asks once more by itself, and the
    /// board shows its ideas with no alert. 0.2.1 showed "Something went
    /// wrong" over an empty board.
    @MainActor
    func testAConnectionLostOnceStillShowsTheBoardWithNoAlert() {
        let app = launch(environment: ["FZ_DEMO_NETWORK": "lost-once"])
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts.firstMatch.exists, "no alert")
        XCTAssertFalse(app.descendants(matching: .any)["feedzzie.list.loadNotice"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["feedzzie.list.loadError"].exists)
    }

    /// A board that cannot load says why in place of its rows, with "Try
    /// again", and never in an alert; the tabs and the "+" stay.
    @MainActor
    func testABoardThatCannotLoadSaysWhyWithTryAgain() {
        let app = launch(environment: ["FZ_DEMO_NETWORK": "lost"])
        let failure = app.descendants(matching: .any)["feedzzie.list.loadError"]
        XCTAssertTrue(failure.waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts.firstMatch.exists, "no alert")
        XCTAssertTrue(labelled("Couldn’t load the ideas", in: app.staticTexts).exists)
        let retry = app.buttons["feedzzie.list.retry"]
        XCTAssertTrue(retry.exists)
        XCTAssertEqual(retry.label, "Try again")
        XCTAssertTrue(app.buttons["feedzzie.list.tab.all"].exists)

        retry.tap()
        settle(2)
        XCTAssertTrue(failure.waitForExistence(timeout: 10), "it still cannot load, and says so again")
        XCTAssertFalse(app.alerts.firstMatch.exists, "no alert")
        XCTAssertTrue(app.buttons["feedzzie.list.newIdea"].isHittable)
    }

    /// A reload that loses the connection keeps the ideas, with a notice under
    /// the tabs and "Try again", and no alert. 0.2.1 emptied the board under
    /// "Something went wrong". Coming back from an idea within a minute of the
    /// board's load sends nothing since 0.3.5 (until 0.3.4 that return was
    /// the reload here), so the reload is a pull past its ten seconds.
    @MainActor
    func testAReloadThatFailsKeepsTheIdeasWithANotice() {
        let app = launch(environment: ["FZ_DEMO_NETWORK": "lost-after-first"])
        let darkMode = row("Dark mode", in: app)
        XCTAssertTrue(darkMode.waitForExistence(timeout: 10))
        let loadedAt = Date()
        darkMode.tap()
        XCTAssertTrue(app.buttons["feedzzie.detail.vote"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let notice = app.descendants(matching: .any)["feedzzie.list.loadNotice"]
        XCTAssertTrue(darkMode.waitForExistence(timeout: 5))
        XCTAssertFalse(notice.waitForExistence(timeout: 2), "the return sent nothing, so nothing failed")
        let wait = loadedAt.addingTimeInterval(refreshCooldown + 0.5).timeIntervalSinceNow
        if wait > 0 { settle(wait) }
        pullTheList(in: app)
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts.firstMatch.exists, "no alert")
        XCTAssertTrue(darkMode.exists, "the ideas stay")
        XCTAssertTrue(app.buttons["feedzzie.list.loadNotice.retry"].isHittable)
        XCTAssertTrue(app.buttons["feedzzie.list.tab.all"].isHittable)
    }

    // MARK: - FeedzzieKit 0.2.2: screenshots

    /// The board with Hazlo's Ocean accent and a long title like Hazlo's, at
    /// its top and scrolled, and its three cases of a lost connection: once
    /// (asked again by itself), always on an empty board, and on a reload
    /// with ideas on screen. Each in English and Spanish, light and dark, at
    /// the default and the largest text size. The same test runs on 0.2.1
    /// for the "before", which shows its alert where 0.2.2 shows none.
    @MainActor
    func testBoardChromeScreenshots() {
        for language in ["en", "es"] {
            for appearance in ["light", "dark"] {
                for largeText in [false, true] {
                    let variant = Variant(language: language, appearance: appearance, largeText: largeText)
                    captureBoardChrome(variant)
                    captureLostConnection(variant)
                }
            }
        }
    }

    /// The pre-iOS 26 branch (the demo's `FZ_LEGACY_DESIGN=1`) drawn on this
    /// system: the material tabs and band, the bordered "+", no subtitle. An
    /// approximation: with no iOS 18 runtime here, iOS 27 draws it.
    @MainActor
    func testLegacyDesignScreenshots() {
        captureBoardChrome(Variant(language: "en", appearance: "light"), legacy: true)
        captureBoardChrome(Variant(language: "en", appearance: "dark"), legacy: true)
        captureBoardChrome(Variant(language: "es", appearance: "dark", largeText: true), legacy: true)
    }

    private func boardEnvironment(_ variant: Variant) -> [String: String] {
        let titles = ["es": "Sugerencias y roadmap", "de": "Vorschläge und Roadmap"]
        return [
            "FZ_DEMO_THEME": "hazlo-ocean",
            "FZ_DEMO_BOARD_TITLE": titles[variant.language] ?? "Suggestions and roadmap",
        ]
    }

    @MainActor
    private func captureBoardChrome(_ variant: Variant, legacy: Bool = false) {
        var environment = boardEnvironment(variant)
        if legacy { environment["FZ_LEGACY_DESIGN"] = "1" }
        let app = launch(variant, environment: environment)
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), variant.name)
        settle(1)
        let prefix = legacy ? "legacy-" : ""
        snapshot("\(prefix)board-top-\(variant.name)")
        drag(app, from: 0.72, to: 0.38)
        settle(1)
        snapshot("\(prefix)board-scrolled-\(variant.name)")
        app.terminate()
    }

    @MainActor
    private func captureLostConnection(_ variant: Variant) {
        func launchLosing(_ mode: String) -> XCUIApplication {
            launch(variant, environment: boardEnvironment(variant).merging(["FZ_DEMO_NETWORK": mode]) { $1 })
        }

        var app = launchLosing("lost-once")
        XCTAssertTrue(eventually(timeout: 10) { self.row("Dark mode", in: app).exists || app.alerts.firstMatch.exists }, variant.name)
        settle(1)
        snapshot("network-lost-once-\(variant.name)")
        app.terminate()

        app = launchLosing("lost")
        XCTAssertTrue(eventually(timeout: 10) {
            app.descendants(matching: .any)["feedzzie.list.loadError"].exists || app.alerts.firstMatch.exists
        }, variant.name)
        settle(1)
        snapshot("network-lost-empty-\(variant.name)")
        app.terminate()

        app = launchLosing("lost-after-first")
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), variant.name)
        // A pull past its ten seconds reloads: since 0.3.5 coming back from an
        // idea within a minute sends nothing (until 0.3.4 it was this reload).
        settle(refreshCooldown + 0.5)
        pullTheList(in: app)
        // 0.2.2 shows its notice; 0.2.1 empties the board, with its alert or
        // without it.
        _ = eventually(timeout: 10) {
            app.descendants(matching: .any)["feedzzie.list.loadNotice"].exists || app.alerts.firstMatch.exists
        }
        settle(1)
        snapshot("network-lost-reload-\(variant.name)")
        app.terminate()
    }

    // MARK: - FeedzzieKit 0.2.4: the list to the bottom edge

    /// At the default text size the list reaches the screen's bottom edge,
    /// with no band under it, and the "+" floats over it, on the screen and
    /// in a sheet as the Hazlo app opens it: scrolled to its end, the last row
    /// ends above the "+", and so do a board that cannot load and the empty
    /// board. 0.2.3 ended the list above a band of the "+"'s own.
    @MainActor
    func testTheListFillsTheScreenAndEndsAboveThePlusAtTheDefaultTextSize() {
        assertTheListFillsTheScreen(Variant(language: "es", appearance: "dark"))
    }

    /// The same at the largest text size.
    @MainActor
    func testTheListFillsTheScreenAndEndsAboveThePlusAtTheLargestTextSize() {
        assertTheListFillsTheScreen(Variant(language: "es", appearance: "dark", largeText: true))
    }

    @MainActor
    private func assertTheListFillsTheScreen(_ variant: Variant) {
        let titles = hazloTitles[variant.language]!
        for screen in ["list", "sheet-pushed"] {
            let context = "\(variant.name), \(screen)"
            let environment = hazloSheetEnvironment(variant)
            var app = launch(screen: screen, variant, environment: environment)
            XCTAssertTrue(row(titles.first, in: app).waitForExistence(timeout: 10), context)
            settle(1)
            assertTheListReachesTheBottomEdge(app, "\(context), the board at its top")
            let last = row(titles.last, in: app)
            scrollToTheEnd(app, until: last)
            XCTAssertTrue(last.exists, "\(context): the last row shows")
            assertWhole(last, aboveThePlusIn: app, "\(context), the last row")
            app.terminate()

            app = launch(screen: screen, variant, environment: environment.merging(["FZ_DEMO_NETWORK": "lost"]) { $1 })
            let failure = app.descendants(matching: .any)["feedzzie.list.loadError"]
            XCTAssertTrue(failure.waitForExistence(timeout: 10), context)
            settle(1)
            assertTheListReachesTheBottomEdge(app, "\(context), the board that cannot load")
            let retry = app.buttons["feedzzie.list.retry"]
            scrollToTheEnd(app, until: retry)
            assertWhole(retry, aboveThePlusIn: app, "\(context), Try again")
            assertWhole(failure, aboveThePlusIn: app, "\(context), the board that cannot load")
            app.terminate()

            app = launch(screen: screen, variant, environment: environment.merging(["FZ_DEMO_IDEAS": "0"]) { $1 })
            let empty = app.descendants(matching: .any)["feedzzie.list.empty"]
            XCTAssertTrue(empty.waitForExistence(timeout: 10), context)
            settle(1)
            scrollToTheEnd(app, until: empty)
            assertWhole(empty, aboveThePlusIn: app, "\(context), the empty board")
            app.terminate()
        }
    }

    /// The board's list: the frame its rows show in.
    @MainActor
    private func boardList(in app: XCUIApplication) -> XCUIElement {
        app.collectionViews.firstMatch
    }

    /// Fails unless the board's list reaches the screen's bottom edge.
    @MainActor
    private func assertTheListReachesTheBottomEdge(_ app: XCUIApplication, _ context: String) {
        let list = boardList(in: app)
        XCTAssertTrue(list.exists, "\(context): the list")
        let screen = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(
            list.frame.maxY, screen.maxY - 1,
            "\(context): the list \(list.frame) ends short of the bottom edge of \(screen)"
        )
    }

    /// Fails unless `element` ends above the "+" and, when it fits between
    /// the tabs and the "+", starts below the tabs: whole on screen.
    @MainActor
    private func assertWhole(_ element: XCUIElement, aboveThePlusIn app: XCUIApplication, _ context: String) {
        let plus = app.buttons["feedzzie.list.newIdea"]
        XCTAssertTrue(element.exists, context)
        XCTAssertTrue(plus.exists, "\(context): the +")
        let frame = element.frame
        let plusFrame = plus.frame
        XCTAssertLessThanOrEqual(frame.maxY, plusFrame.minY + 1, "\(context) \(frame) ends under the + \(plusFrame)")
        let tabs = app.buttons["feedzzie.list.tab.all"].frame
        if frame.height <= plusFrame.minY - tabs.maxY {
            XCTAssertGreaterThanOrEqual(frame.minY, tabs.maxY - 1, "\(context) \(frame) starts under the tabs \(tabs)")
        }
    }

    /// Swipes the board up until `element` shows and stops moving: the end
    /// of the board.
    @MainActor
    private func scrollToTheEnd(_ app: XCUIApplication, until element: XCUIElement) {
        var previous = CGRect.null
        for _ in 0..<40 {
            app.swipeUp(velocity: .fast)
            settle(0.8)
            guard element.exists else { continue }
            if element.frame == previous { break }
            previous = element.frame
        }
        settle(1)
    }

    // MARK: - FeedzzieKit 0.2.3: screenshots

    /// The board with the Hazlo app's ideas (`FZ_DEMO_CONTENT=hazlo`) in
    /// Spanish and German, light and dark, at the default and the largest
    /// text size: at its top, scrolled to its end, unable to load, and with
    /// the notice of a reload that failed. The same test runs on 0.2.2 for
    /// the "before".
    @MainActor
    func testLargestTextSizeScreenshots() {
        for language in ["es", "de"] {
            for appearance in ["light", "dark"] {
                for largeText in [false, true] {
                    captureHazloBoard(Variant(language: language, appearance: appearance, largeText: largeText))
                }
            }
        }
    }

    /// The first and the last row's title of the Hazlo app's ideas, by
    /// language.
    private let hazloTitles = [
        "es": (first: "Exportar las estadísticas en CSV", last: "Temporizador para los hábitos con minutos"),
        "de": (first: "Statistiken als CSV exportieren", last: "Timer für Gewohnheiten mit Minuten"),
        "en": (first: "Export statistics as CSV", last: "Timer for habits with minutes"),
    ]

    private func hazloEnvironment(_ variant: Variant) -> [String: String] {
        boardEnvironment(variant).merging(["FZ_DEMO_CONTENT": "hazlo"]) { $1 }
    }

    @MainActor
    private func captureHazloBoard(_ variant: Variant) {
        let titles = hazloTitles[variant.language]!
        var app = launch(variant, environment: hazloEnvironment(variant))
        XCTAssertTrue(row(titles.first, in: app).waitForExistence(timeout: 10), variant.name)
        settle(1)
        snapshot("text-top-\(variant.name)")
        scrollToTheEnd(app, until: row(titles.last, in: app))
        snapshot("text-end-\(variant.name)")
        app.terminate()

        app = launch(variant, environment: hazloEnvironment(variant).merging(["FZ_DEMO_NETWORK": "lost"]) { $1 })
        XCTAssertTrue(app.descendants(matching: .any)["feedzzie.list.loadError"].waitForExistence(timeout: 10), variant.name)
        settle(1)
        snapshot("text-offline-\(variant.name)")
        app.terminate()

        app = launch(variant, environment: hazloEnvironment(variant).merging(["FZ_DEMO_NETWORK": "lost-after-first"]) { $1 })
        XCTAssertTrue(row(titles.first, in: app).waitForExistence(timeout: 10), variant.name)
        // A pull past its ten seconds reloads: since 0.3.5 coming back from an
        // idea within a minute sends nothing (until 0.3.4 it was this reload).
        settle(refreshCooldown + 0.5)
        pullTheList(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["feedzzie.list.loadNotice"].waitForExistence(timeout: 10), variant.name)
        settle(1)
        snapshot("text-notice-\(variant.name)")
        app.terminate()
    }

    // MARK: - FeedzzieKit 0.2.4: the header holds still

    /// In a sheet, pushed from Settings › About as the Hazlo app opens it, the
    /// header holds still: the title covers none of the bar's buttons, and
    /// after each short drag up or down the bar, the title and the tabs are
    /// where they were at the top, and stay there. In 0.2.3 the large title
    /// stopped halfway into the bar over the back button, and flickered
    /// between large and small with the tabs jumping under it.
    @MainActor
    func testTheHeaderHoldsStillOnShortDragsInASheet() {
        assertTheHeaderHoldsStill(screen: "sheet-pushed")
    }

    /// The same with the board pushed on the whole screen.
    @MainActor
    func testTheHeaderHoldsStillOnShortDragsOnTheScreen() {
        assertTheHeaderHoldsStill(screen: "list")
    }

    /// Where the bar, its buttons, the board's title (each copy: large and
    /// small) and the "All" tab are at one moment.
    private struct Header: CustomStringConvertible {
        var bar = CGRect.null
        var buttons: [CGRect] = []
        var titles: [CGRect] = []
        var tabs = CGRect.null

        /// Whether `other` puts every part within `tolerance` points of here.
        func matches(_ other: Header, tolerance: CGFloat = 1) -> Bool {
            func near(_ a: CGRect, _ b: CGRect) -> Bool {
                abs(a.minY - b.minY) <= tolerance && abs(a.height - b.height) <= tolerance
                    && abs(a.minX - b.minX) <= tolerance && abs(a.width - b.width) <= tolerance
            }
            return near(bar, other.bar) && near(tabs, other.tabs)
                && buttons.count == other.buttons.count && zip(buttons, other.buttons).allSatisfy { near($0, $1) }
                && titles.count == other.titles.count && zip(titles, other.titles).allSatisfy { near($0, $1) }
        }

        var description: String {
            "bar \(bar), buttons \(buttons), titles \(titles), tabs \(tabs)"
        }
    }

    /// The header as it is now, read in one snapshot of the app so its parts
    /// are seen at the same moment.
    @MainActor
    private func header(_ app: XCUIApplication, title: String) -> Header {
        var header = Header()
        guard let root = try? app.snapshot() else { return header }
        func walk(_ element: XCUIElementSnapshot, inBar: Bool) {
            var inBar = inBar
            if element.elementType == .navigationBar, header.bar.isNull {
                header.bar = element.frame
                inBar = true
            }
            if inBar, element.elementType == .button {
                header.buttons.append(element.frame)
            }
            if element.elementType == .staticText, element.label == title {
                header.titles.append(element.frame)
            }
            if element.identifier == "feedzzie.list.tab.all" {
                header.tabs = element.frame
            }
            for child in element.children {
                walk(child, inBar: inBar)
            }
        }
        walk(root, inBar: false)
        header.titles.sort { ($0.minY, $0.height) < ($1.minY, $1.height) }
        return header
    }

    @MainActor
    private func assertTheHeaderHoldsStill(screen: String) {
        let variant = Variant(language: "es", appearance: "dark")
        let title = hazloBoardTitles[variant.language]!
        let app = launch(screen: screen, variant, environment: hazloSheetEnvironment(variant))
        XCTAssertTrue(row(hazloTitles[variant.language]!.first, in: app).waitForExistence(timeout: 10), screen)
        // Every drag runs and is measured even after one fails, so the
        // result (and a recording of the run) shows the whole walk.
        continueAfterFailure = true
        headerLogName = "header-\(screen)"
        settle(1.5)

        assertTheTitleCoversNoButton(app, title: title, "\(screen), at the top")
        let top = assertStill(app, title: title, "\(screen), at the top")
        // Short drags up and down near the top, where a large title would be
        // shrinking, each held still before it lets go, so the list does not
        // fling.
        let drags: [(CGFloat, CGFloat)] = [
            (0.62, 0.56), (0.56, 0.61), (0.61, 0.53), (0.53, 0.58),
            (0.58, 0.50), (0.50, 0.57), (0.57, 0.52), (0.52, 0.62),
        ]
        for (index, (start, end)) in drags.enumerated() {
            drag(app, from: start, to: end)
            settle(0.8)
            let context = "\(screen), after drag \(index + 1) (\(start) → \(end))"
            let now = assertStill(app, title: title, context)
            assertTheTitleCoversNoButton(app, title: title, context)
            XCTAssertTrue(now.matches(top), "\(context): the header moved from where it was at the top:\n  \(top)\n  \(now)")
        }
        // The drags add up to none: back at the top, with a few more short
        // ones down (in a sheet a fast swipe down would close it, and a long
        // drag would reload the board).
        for _ in 0..<3 {
            drag(app, from: 0.52, to: 0.58)
            settle(0.5)
        }
        settle(1)
        assertTheTitleCoversNoButton(app, title: title, "\(screen), back at the top")
        let back = assertStill(app, title: title, "\(screen), back at the top")
        XCTAssertTrue(back.matches(top), "\(screen), back at the top: the header is not where it was:\n  \(top)\n  \(back)")
        app.terminate()
    }

    /// Fails unless the board's title shows and covers none of the bar's
    /// buttons.
    @MainActor
    private func assertTheTitleCoversNoButton(_ app: XCUIApplication, title: String, _ context: String) {
        let now = header(app, title: title)
        note("\(context): \(now)")
        XCTAssertFalse(now.titles.isEmpty, "\(context): no title on screen, \(now)")
        XCTAssertFalse(now.buttons.isEmpty, "\(context): no button in the bar, \(now)")
        for title in now.titles {
            for button in now.buttons {
                XCTAssertFalse(title.intersects(button), "\(context): the title \(title) over the button \(button)")
            }
        }
    }

    /// Fails when the header moves while nothing touches the screen: six
    /// looks at it over about a second and a half. Returns the first.
    @MainActor
    @discardableResult
    private func assertStill(_ app: XCUIApplication, title: String, _ context: String) -> Header {
        var looks = [header(app, title: title)]
        for _ in 0..<5 {
            settle(0.25)
            looks.append(header(app, title: title))
        }
        let report = looks.map(\.description).joined(separator: "\n  ")
        note("\(context):\n  \(report)")
        XCTAssertTrue(looks.allSatisfy { $0.matches(looks[0]) }, "\(context): the header moved while nothing touched it:\n  \(report)")
        return looks[0]
    }

    /// The name the header's measures are saved under, next to the
    /// screenshots and attached to the result.
    private var headerLogName = "header"
    private var headerLog: [String] = []

    /// Adds `line` to the header's measures and saves them all so far, so a
    /// test stopped halfway still leaves them.
    @MainActor
    private func note(_ line: String) {
        headerLog.append(line)
        let text = headerLog.joined(separator: "\n")
        let attachment = XCTAttachment(string: line)
        attachment.name = headerLogName
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["FZ_SCREENSHOT_DIR"] {
            try? text.write(
                to: URL(fileURLWithPath: directory).appendingPathComponent("\(headerLogName).txt"),
                atomically: true,
                encoding: .utf8
            )
        }
    }

    // MARK: - FeedzzieKit 0.2.4: screenshots

    /// The Hazlo app's board title, by language.
    private let hazloBoardTitles = ["es": "Ideas y roadmap", "de": "Ideen & Roadmap", "en": "Ideas & Roadmap"]

    /// The board as the Hazlo app shows it: its ideas, its title, its Ocean
    /// accent and no "Powered by Feedzzie".
    private func hazloSheetEnvironment(_ variant: Variant) -> [String: String] {
        hazloEnvironment(variant).merging([
            "FZ_DEMO_BOARD_TITLE": hazloBoardTitles[variant.language]!,
            "FZ_DEMO_BRANDING": "off",
        ]) { $1 }
    }

    /// The board in a sheet as the Hazlo app opens it, in Spanish and
    /// German, light and dark, at the default and the largest text size: at
    /// its top, halfway down with rows under the "+", and at its end. The
    /// same test runs on 0.2.3 for the "before".
    @MainActor
    func testFullScreenListScreenshots() {
        for language in ["es", "de"] {
            for appearance in ["light", "dark"] {
                for largeText in [false, true] {
                    let variant = Variant(language: language, appearance: appearance, largeText: largeText)
                    let titles = hazloTitles[language]!
                    let app = launch(screen: "sheet-pushed", variant, environment: hazloSheetEnvironment(variant))
                    XCTAssertTrue(row(titles.first, in: app).waitForExistence(timeout: 10), variant.name)
                    settle(1.5)
                    snapshot("lista-arriba-\(variant.name)")
                    drag(app, from: 0.75, to: 0.45)
                    settle(1)
                    snapshot("lista-media-\(variant.name)")
                    scrollToTheEnd(app, until: row(titles.last, in: app))
                    snapshot("lista-final-\(variant.name)")
                    app.terminate()
                }
            }
        }
    }

    // MARK: - FeedzzieKit 0.3.0: the tabs hold still through a reload

    /// The pull of the Hazlo app's recording, in a sheet pushed from Settings ›
    /// About: three that start on the tabs, drifting sideways as a thumb does,
    /// then three that start on the list. In 0.2.4 the row had a refresh
    /// control of its own: a pull on it hid the tabs below their own edge, left
    /// its spinner in their place and slid them sideways for good, until
    /// "All" was off the screen.
    @MainActor
    func testTheTabsHoldStillThroughReloadsInASheet() {
        assertTheTabsHoldStill(screen: "sheet-pushed", Variant(language: "en", appearance: "dark"))
    }

    /// The same with the board pushed on the whole screen.
    @MainActor
    func testTheTabsHoldStillThroughReloadsOnTheScreen() {
        assertTheTabsHoldStill(screen: "list", Variant(language: "en", appearance: "light"))
    }

    /// The same on the whole screen at the largest text size, where the row
    /// scrolls furthest.
    @MainActor
    func testTheTabsHoldStillThroughReloadsAtTheLargestTextSize() {
        assertTheTabsHoldStill(screen: "list", Variant(language: "en", appearance: "dark", largeText: true))
    }

    /// The same on the whole screen on the pre-iOS 26 branch, whose band is a
    /// safe-area inset.
    @MainActor
    func testTheTabsHoldStillThroughReloadsBeforeiOS26() {
        assertTheTabsHoldStill(
            screen: "list",
            Variant(language: "en", appearance: "dark"),
            environment: ["FZ_LEGACY_DESIGN": "1"]
        )
    }

    /// An empty board keeps its tabs where they were through reloads.
    @MainActor
    func testAnEmptyBoardKeepsItsTabsThroughReloads() {
        let variant = Variant(language: "en", appearance: "dark")
        let app = launch(
            screen: "sheet-pushed",
            variant,
            environment: reloadEnvironment(variant).merging(["FZ_DEMO_IDEAS": "0"]) { $1 }
        )
        let all = app.buttons["feedzzie.list.tab.all"]
        XCTAssertTrue(app.descendants(matching: .any)["feedzzie.list.empty"].firstMatch.waitForExistence(timeout: 10))
        continueAfterFailure = true
        settle(1.5)
        let screen = app.windows.firstMatch.frame
        let place = all.frame
        let origin = rowOrigin()
        XCTAssertTrue(screen.contains(place), "the first tab \(place) is not whole on \(screen)")
        for index in 1...2 {
            waitOutTheRefreshCooldown(all)
            let label = all.label
            pullTheList(in: app)
            assertHolds(all, at: place, on: screen, rowAt: origin, throughAReloadThatChanges: all, from: label, "empty board, pull \(index)")
        }
        app.terminate()
    }

    /// A reload that fails says so under the tabs, which stay where they
    /// were, and the ideas stay too.
    @MainActor
    func testAFailedReloadKeepsTheTabsWhereTheyWere() {
        let variant = Variant(language: "en", appearance: "dark")
        let app = launch(
            screen: "sheet-pushed",
            variant,
            environment: reloadEnvironment(variant).merging(["FZ_DEMO_NETWORK": "lost-after-first"]) { $1 }
        )
        let all = app.buttons["feedzzie.list.tab.all"]
        XCTAssertTrue(row(hazloTitles[variant.language]!.first, in: app).waitForExistence(timeout: 10))
        continueAfterFailure = true
        settle(1.5)
        let screen = app.windows.firstMatch.frame
        let place = all.frame
        let origin = rowOrigin()
        waitOutTheRefreshCooldown(all)
        pullTheList(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["feedzzie.list.loadNotice"].firstMatch.waitForExistence(timeout: 10))
        settle(1)
        assertTheRowStayed(at: origin, moments: 1, "during the reload that fails")
        assertHolds(all, at: place, on: screen, for: 1, "after the reload failed")
        snapshot("pastillas-recarga-fallida-\(variant.name)")
        XCTAssertTrue(row(hazloTitles[variant.language]!.first, in: app).exists, "the ideas stay")
        app.terminate()
    }

    /// A tab far along the row, chosen and on screen, stays chosen and where
    /// it is through reloads: the row does not go back to its start.
    @MainActor
    func testASelectedTabFarAlongTheRowStaysSelectedThroughReloads() {
        let variant = Variant(language: "en", appearance: "light")
        let app = launch(screen: "sheet-pushed", variant, environment: reloadEnvironment(variant))
        let all = app.buttons["feedzzie.list.tab.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        XCTAssertTrue(eventually(timeout: 10) { all.label.contains("(") }, all.label)
        continueAfterFailure = true
        settle(1.5)
        let screen = app.windows.firstMatch.frame
        let shipped = app.buttons["feedzzie.list.tab.shipped"]
        slideTheTabs(in: app, by: -260)
        settle(1)
        XCTAssertTrue(screen.contains(shipped.frame), "\(shipped.frame) is not whole on \(screen)")
        var label = all.label
        shipped.tap()
        XCTAssertTrue(wait(shipped, selected: true))
        // Since 0.3.5 a tab of a board whose "All" fits one page, loaded less
        // than a minute ago, sends nothing (until 0.3.4 it reloaded, and this
        // waited for that reload to end): "All" keeps its number.
        settle(reloadSeconds + 1)
        XCTAssertEqual(all.label, label, "the tab sent a request")
        let place = shipped.frame
        let origin = rowOrigin()
        for index in 1...2 {
            waitOutTheRefreshCooldown(all)
            label = all.label
            pullTheList(in: app)
            assertHolds(shipped, at: place, on: screen, rowAt: origin, throughAReloadThatChanges: all, from: label, "selected tab, pull \(index)")
            XCTAssertTrue(shipped.isSelected, "selected tab, pull \(index): no longer selected")
        }
        snapshot("pastillas-pestana-lejana-\(variant.name)")
        app.terminate()
    }

    /// A row the person scrolled by hand stays where they left it through
    /// reloads.
    @MainActor
    func testARowScrolledByHandStaysWhereItWasLeftThroughReloads() {
        let variant = Variant(language: "en", appearance: "dark")
        let app = launch(screen: "sheet-pushed", variant, environment: reloadEnvironment(variant))
        let all = app.buttons["feedzzie.list.tab.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        XCTAssertTrue(eventually(timeout: 10) { all.label.contains("(") }, all.label)
        continueAfterFailure = true
        settle(1.5)
        let screen = app.windows.firstMatch.frame
        let start = all.frame
        slideTheTabs(in: app, by: -90)
        settle(1)
        let place = all.frame
        let origin = rowOrigin()
        XCTAssertLessThan(place.minX, start.minX - 40, "the row did not move under the finger")
        for index in 1...2 {
            waitOutTheRefreshCooldown(all)
            let label = all.label
            pullTheList(in: app)
            assertHolds(all, at: place, on: screen, rowAt: origin, throughAReloadThatChanges: all, from: label, "row scrolled by hand, pull \(index)")
        }
        snapshot("pastillas-fila-movida-a-mano-\(variant.name)")
        app.terminate()
    }

    /// On the whole screen, a sideways swipe on the row that drifts a little
    /// down still scrolls it, and a tap on a tab it brought on screen still
    /// selects that tab: the row ignores only a drag more vertical than
    /// sideways.
    @MainActor
    func testASidewaysSwipeScrollsTheTabsAndATapSelectsOne() {
        let app = launch()
        let all = app.buttons["feedzzie.list.tab.all"]
        let shipped = app.buttons["feedzzie.list.tab.shipped"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        XCTAssertTrue(eventually { all.label.contains("(") }, all.label)
        settle(1.5)
        let screen = app.windows.firstMatch.frame
        let start = all.frame
        XCTAssertGreaterThan(shipped.frame.maxX, screen.maxX, "\(shipped.frame) is already whole on \(screen)")
        let from = tabRow(in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        from.press(
            forDuration: 0.05,
            thenDragTo: from.withOffset(CGVector(dx: -200, dy: 16)),
            withVelocity: .slow,
            thenHoldForDuration: 0.3
        )
        settle(1)
        XCTAssertLessThan(all.frame.minX, start.minX - 60, "the row did not follow the swipe: \(all.frame), from \(start)")
        XCTAssertTrue(screen.contains(shipped.frame), "\(shipped.frame) is not whole on \(screen)")
        shipped.tap()
        XCTAssertTrue(wait(shipped, selected: true), "the tapped tab is not selected")
        XCTAssertFalse(all.isSelected)
    }

    // MARK: - FeedzzieKit 0.3.0: a second quick pull sends nothing

    /// Two quick pulls on the board as the Hazlo app shows it, on the whole
    /// screen: the first, ten seconds after the board loaded, reloads it; the
    /// second, a few seconds after that reload, reaches the refresh control
    /// once, sends no request, keeps the ideas and the tabs where they were,
    /// and its indicator closes at once, in one go. Saves the board after each
    /// pull, and what the demo noted of the second in a note.
    @MainActor
    func testASecondQuickPullSendsNothingAndKeepsTheBoard() {
        assertASecondQuickPullSendsNothing(Variant(language: "en", appearance: "light"))
    }

    /// The same in dark mode at the largest text size.
    @MainActor
    func testASecondQuickPullSendsNothingInDarkAtTheLargestTextSize() {
        assertASecondQuickPullSendsNothing(Variant(language: "en", appearance: "dark", largeText: true))
    }

    @MainActor
    private func assertASecondQuickPullSendsNothing(_ variant: Variant) {
        let name = "list-\(variant.name)"
        let app = launch(screen: "list", variant, environment: reloadEnvironment(variant))
        let all = app.buttons["feedzzie.list.tab.all"]
        let firstIdea = row(hazloTitles[variant.language]!.first, in: app)
        XCTAssertTrue(all.waitForExistence(timeout: 10), name)
        XCTAssertTrue(eventually(timeout: 10) { all.label.contains("(") }, "\(name): \(all.label)")
        noteTheBoardsLoad(all)
        XCTAssertTrue(firstIdea.waitForExistence(timeout: 5), name)
        continueAfterFailure = true
        settle(1.5)
        let window = app.windows.firstMatch.frame
        let place = all.frame
        let origin = rowOrigin()

        // The first pull, ten seconds after the board loaded: it reloads.
        waitOutTheRefreshCooldown(all)
        let beforeTheFirst = newTabsMoments().last
        let firstPull = Date()
        var label = all.label
        pullTheList(in: app)
        assertHolds(all, at: place, on: window, rowAt: origin, throughAReloadThatChanges: all, from: label, "\(name), first pull")
        snapshot("recarga-rapida-1-\(name)")

        // The second, at once: it reaches the refresh control, and nothing is
        // sent and nothing changes.
        label = all.label
        let beforeTheSecond = newTabsMoments().last
        let sent = beforeTheSecond?.requests
        XCTAssertEqual(
            beforeTheSecond.map(\.pulls), beforeTheFirst.map { $0.pulls + 1 },
            "\(name): the first pull did not reach the refresh control once"
        )
        let secondPull = Date()
        pullTheList(in: app)
        // A reload sent would have ended by now.
        settle(reloadSeconds + 1)
        // The reload ended at least `reloadSeconds` after the first pull began.
        XCTAssertLessThan(
            secondPull.timeIntervalSince(firstPull) - reloadSeconds, refreshCooldown,
            "\(name): the second pull came after the ten seconds"
        )
        let moments = newTabsMoments()
        let open = moments.map(\.isReloading)
        let shown = moments.filter(\.isReloading)
        let openings = zip([false] + open, open).filter { !$0.0 && $0.1 }.count
        let reached = (moments.last?.pulls ?? 0) - (beforeTheSecond?.pulls ?? 0)
        saveNote(
            "recarga-rapida-2-\(name)",
            "pulls that reached the refresh control: first \(beforeTheFirst.map { String($0.pulls) } ?? "?")"
                + " -> \(beforeTheSecond.map { String($0.pulls) } ?? "?"), second -> \(moments.last.map { String($0.pulls) } ?? "?")\n"
                + "requests before the second pull: \(sent.map { String($0) } ?? "?"), after: \(moments.last.map { String($0.requests) } ?? "?")\n"
                + "indicator open: \(shown.count) of \(moments.count) moments at 30 a second, opened \(openings) time(s)\n"
                + "\"All\" before: \(label), after: \(all.label)\n"
        )
        XCTAssertNotNil(sent, "\(name): the demo noted no requests")
        XCTAssertEqual(reached, 1, "\(name): the second pull reached the refresh control \(reached) times")
        XCTAssertEqual(moments.last?.requests, sent, "\(name): the second pull sent a request")
        XCTAssertEqual(all.label, label, "\(name): the second pull reloaded the board")
        XCTAssertLessThanOrEqual(openings, 1, "\(name): the indicator opened \(openings) times")
        XCTAssertLessThanOrEqual(shown.count, 75, "\(name): the indicator stayed open \(shown.count) moments")
        XCTAssertEqual(moments.last?.isReloading, false, "\(name): the indicator is still open")
        let strays = shown.filter { abs($0.origin.x - origin.x) > 1 || abs($0.origin.y - origin.y) > 1 }
        XCTAssertTrue(strays.isEmpty, "\(name): under the indicator the tabs left \(origin), at \(strays.prefix(4).map(\.origin))")
        assertHolds(all, at: place, on: window, for: 1, "\(name), after the second pull")
        XCTAssertTrue(firstIdea.exists, "\(name): the ideas went")
        XCTAssertFalse(app.descendants(matching: .any)["feedzzie.list.loading"].exists, "\(name): the board shows a load")
        XCTAssertFalse(app.descendants(matching: .any)["feedzzie.list.loadNotice"].exists, "\(name): the board shows a failure")
        snapshot("recarga-rapida-2-\(name)")
        app.terminate()
    }

    // MARK: - The roadmap

    /// A pull on the roadmap more than ten seconds after its load is sent,
    /// and its reload outlasts the pull (`FZ_DEMO_SLOW_RELOADS`): the reload
    /// runs to its end with the indicator open, the columns and their cards
    /// stay, and no alert shows. Without its own task the pull's reload was
    /// cancelled, and the roadmap lost its columns to "Network error:
    /// cancelled". Saves the roadmap after the reload.
    @MainActor
    func testASlowRoadmapPullKeepsTheColumnsWithNoAlert() {
        let app = launch(screen: "roadmap", environment: ["FZ_DEMO_SLOW_RELOADS": "\(roadmapReloadSeconds)"])
        let board = app.descendants(matching: .any)["feedzzie.roadmap.board"]
        XCTAssertTrue(board.waitForExistence(timeout: 10), "the roadmap did not load")
        let loadedAt = Date()
        let cards = roadmapTitles.map { row($0, in: app) }
        for (title, card) in zip(roadmapTitles, cards) {
            XCTAssertTrue(card.waitForExistence(timeout: 5), "the roadmap shows no \"\(title)\"")
        }
        continueAfterFailure = true

        // More than ten seconds after the load, so the pull is sent.
        let wait = loadedAt.addingTimeInterval(refreshCooldown + 0.5).timeIntervalSinceNow
        if wait > 0 { settle(wait) }
        let pulled = Date()
        pullTheRoadmap(in: app)
        // The gesture returns once the app is idle: after the indicator closed.
        let indicatorOpen = Date().timeIntervalSince(pulled)
        let alert = app.alerts.firstMatch
        let alertShown = alert.waitForExistence(timeout: max(roadmapReloadSeconds + 2 - indicatorOpen, 2))
        let alertText = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " / ")
        saveNote(
            "hoja-de-ruta-recarga-lenta",
            "reload takes \(roadmapReloadSeconds) s; the pull came \(String(format: "%.1f", pulled.timeIntervalSince(loadedAt))) s after the load\n"
                + "pull until the app was idle: \(String(format: "%.1f", indicatorOpen)) s\n"
                + "alert: \(alertShown ? alertText : "none")\n"
                + "cards after: \(cards.filter(\.exists).count) of \(cards.count)\n"
        )
        XCTAssertFalse(alertShown, "the reload failed: \(alertText)")
        XCTAssertGreaterThanOrEqual(
            indicatorOpen, roadmapReloadSeconds,
            "the indicator closed \(indicatorOpen) s after the pull, before the reload could end"
        )
        XCTAssertTrue(board.exists, "the roadmap lost its board")
        for (title, card) in zip(roadmapTitles, cards) {
            XCTAssertTrue(card.exists, "the roadmap lost \"\(title)\"")
        }
        snapshot("hoja-de-ruta-recarga-lenta")
        app.terminate()
    }

    /// How long a roadmap reload takes in `testASlowRoadmapPull…`
    /// (`FZ_DEMO_SLOW_RELOADS`): the 4 s with which the reload was seen
    /// cancelled.
    private let roadmapReloadSeconds: TimeInterval = 4

    /// The demo's ideas on the roadmap, one column after another: open, under
    /// consideration, in progress and shipped.
    private let roadmapTitles = ["Dark mode", "Apple Watch app", "Export to CSV", "Widget support", "Face ID lock"]

    // MARK: - The branding footer

    /// The footer, the Feedzzie sign before "Powered by Feedzzie", ends the
    /// board's list, the new-idea sheet's form and the roadmap; nothing is
    /// pinned at the bottom. With branding on, each shows it once, at its end:
    /// one button with the link trait that reads "Powered by Feedzzie", at
    /// least 44 pt tall and whole on the screen; on the board the "+" does not
    /// cover it, and in the sheet it sits at the sheet's foot, under the last
    /// field.
    @MainActor
    func testTheBrandingFooterEndsTheBoardTheSheetAndTheRoadmap() {
        var app = launch()
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), "the board did not load")
        // Every check below reports, so one run shows them all.
        continueAfterFailure = true
        let boardBrand = branding(in: app)
        XCTAssertFalse(boardBrand.exists && boardBrand.isHittable, "the footer shows at the board's top: it is pinned")
        scrollToTheEnd(app, until: boardBrand)
        assertBranding(boardBrand, in: app, "the board")
        assertWhole(boardBrand, aboveThePlusIn: app, "the board's footer")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "feedzzie.branding").count, 1, "one footer on the board")

        openTheNewIdeaSheet(app, "the board")
        if let sheetBrand = scrollTheSheetToItsFooter(app) {
            assertBranding(sheetBrand, in: app, "the sheet")
            assertAtTheSheetsFoot(sheetBrand, below: sheetEmail(in: app), in: app, "the sheet")
        } else {
            XCTFail("no footer in the sheet")
        }
        app.terminate()

        app = launch(screen: "roadmap")
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), "the roadmap did not load")
        continueAfterFailure = true
        let roadmapBrand = branding(in: app)
        scrollToTheEnd(app, until: roadmapBrand)
        assertBranding(roadmapBrand, in: app, "the roadmap")
        app.terminate()
    }

    /// With branding off (`FZ_DEMO_BRANDING=off`, as a white-label host sets
    /// it) neither the board, scrolled to its end, nor its new-idea sheet, nor
    /// the roadmap shows the footer, and the board's last idea still ends
    /// above the "+".
    @MainActor
    func testWithBrandingOffNoScreenShowsTheFooter() {
        var app = launch(environment: ["FZ_DEMO_BRANDING": "off"])
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), "the board did not load")
        continueAfterFailure = true
        let last = row("Offline mode", in: app)
        scrollToTheEnd(app, until: last)
        XCTAssertFalse(branding(in: app).exists, "a footer on the board")
        assertWhole(last, aboveThePlusIn: app, "the board's last idea")

        openTheNewIdeaSheet(app, "branding off")
        settle(1)
        XCTAssertFalse(branding(in: app).exists, "a footer in the sheet")
        app.terminate()

        app = launch(screen: "roadmap", environment: ["FZ_DEMO_BRANDING": "off"])
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), "the roadmap did not load")
        settle(1)
        XCTAssertFalse(branding(in: app).exists, "a footer on the roadmap")
        app.terminate()
    }

    /// The footer where it shows: at the end of the board's list, at the foot
    /// of the new-idea sheet and at the end of the roadmap; in Spanish, as the
    /// design draws it, in light and dark and at the largest text size, and in
    /// English in light. With branding off, the board's end and the sheet.
    /// Saved as `marca-…`.
    @MainActor
    func testBrandingFooterScreenshots() {
        let variants = [
            Variant(language: "es", appearance: "light"),
            Variant(language: "es", appearance: "dark"),
            Variant(language: "es", appearance: "light", largeText: true),
            Variant(language: "es", appearance: "dark", largeText: true),
            Variant(language: "en", appearance: "light"),
        ]
        for variant in variants {
            captureBoardAndSheetBranding(variant)
            captureRoadmapBranding(variant)
        }

        for appearance in ["light", "dark"] {
            captureSheetBrandingWithRules(Variant(language: "es", appearance: appearance))
        }

        let variant = Variant(language: "es", appearance: "light")
        let app = launch(variant, environment: ["FZ_DEMO_BRANDING": "off"])
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), "branding off: the board did not load")
        scrollToTheEnd(app, until: row("Offline mode", in: app))
        XCTAssertFalse(branding(in: app).exists, "branding off: a footer on the board")
        snapshot("marca-apagada-tablero-final-\(variant.name)")
        openTheNewIdeaSheet(app, "branding off")
        settle(1)
        XCTAssertFalse(branding(in: app).exists, "branding off: a footer in the sheet")
        snapshot("marca-apagada-nueva-idea-\(variant.name)")
        app.terminate()
    }

    /// The board scrolled to its end, then its new-idea sheet scrolled to its
    /// foot, each with the footer.
    @MainActor
    private func captureBoardAndSheetBranding(_ variant: Variant) {
        let app = launch(variant)
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), "\(variant.name): the board did not load")
        let boardBrand = branding(in: app)
        scrollToTheEnd(app, until: boardBrand)
        assertBranding(boardBrand, in: app, label: brandingLabel(variant), "the board, \(variant.name)")
        assertWhole(boardBrand, aboveThePlusIn: app, "the board's footer, \(variant.name)")
        snapshot("marca-tablero-final-\(variant.name)")
        saveFrame(of: boardBrand, as: "marca-tablero-final-\(variant.name)")

        openTheNewIdeaSheet(app, variant.name)
        let sheetBrand = scrollTheSheetToItsFooter(app)
        XCTAssertNotNil(sheetBrand, "\(variant.name): no footer in the sheet")
        if let sheetBrand {
            assertBranding(sheetBrand, in: app, label: brandingLabel(variant), "the sheet, \(variant.name)")
            assertAtTheSheetsFoot(sheetBrand, below: sheetEmail(in: app), in: app, "the sheet, \(variant.name)")
        }
        snapshot("marca-nueva-idea-\(variant.name)")
        if let sheetBrand { saveFrame(of: sheetBrand, as: "marca-nueva-idea-\(variant.name)") }
        app.terminate()
    }

    /// The new-idea sheet with the board's rules (`FZ_DEMO_RULES=on`),
    /// scrolled to its footer, which ends the form at the sheet's foot, under
    /// the rules.
    @MainActor
    private func captureSheetBrandingWithRules(_ variant: Variant) {
        let app = launch(variant, environment: ["FZ_DEMO_RULES": "on"])
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), "\(variant.name): the board did not load")
        openTheNewIdeaSheet(app, variant.name)
        let rules = app.switches["feedzzie.submit.rules.accept"]
        XCTAssertTrue(rules.waitForExistence(timeout: 2), "\(variant.name): the rules")
        let brand = scrollTheSheetToItsFooter(app)
        XCTAssertNotNil(brand, "\(variant.name): no footer in the sheet with the rules")
        if let brand {
            assertBranding(brand, in: app, label: brandingLabel(variant), "the sheet with the rules, \(variant.name)")
            assertAtTheSheetsFoot(brand, below: rules, in: app, "the sheet with the rules, \(variant.name)")
            snapshot("marca-nueva-idea-reglas-\(variant.name)")
            saveFrame(of: brand, as: "marca-nueva-idea-reglas-\(variant.name)")
        }
        app.terminate()
    }

    /// In the new-idea sheet the footer sits at the sheet's foot, under the
    /// last field, while the form is shorter than the sheet, and the keyboard
    /// does not lift it: it stays where it was, under the keyboard, while the
    /// user writes. With the board's rules the form is longer, and the footer
    /// ends it, at the foot, under the rules.
    @MainActor
    func testTheSheetFooterSitsAtTheSheetsFootAndTheKeyboardCoversIt() {
        let variant = Variant(language: "es", appearance: "light")
        var app = launch(variant)
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), "the board did not load")
        continueAfterFailure = true
        openTheNewIdeaSheet(app, "rules off")
        guard let brand = scrollTheSheetToItsFooter(app) else {
            XCTFail("no footer in the sheet")
            return
        }
        assertAtTheSheetsFoot(brand, below: sheetEmail(in: app), in: app, "rules off")
        let resting = brand.frame
        let title = app.descendants(matching: .any)["feedzzie.submit.title"]
        title.tap()
        title.typeText("Un recordatorio")
        settle(1.5)
        XCTAssertEqual(brand.frame.minY, resting.minY, accuracy: 1, "the keyboard moved the footer from \(resting) to \(brand.frame)")
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            XCTAssertGreaterThanOrEqual(
                brand.frame.minY, keyboard.frame.minY - 1,
                "the footer \(brand.frame) rides above the keyboard \(keyboard.frame)"
            )
        }
        snapshot("marca-nueva-idea-teclado-\(variant.name)")
        app.terminate()

        app = launch(variant, environment: ["FZ_DEMO_RULES": "on"])
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), "rules on: the board did not load")
        continueAfterFailure = true
        openTheNewIdeaSheet(app, "rules on")
        let rules = app.switches["feedzzie.submit.rules.accept"]
        XCTAssertTrue(rules.waitForExistence(timeout: 2), "rules on: the rules")
        if let ruled = scrollTheSheetToItsFooter(app) {
            assertAtTheSheetsFoot(ruled, below: rules, in: app, "rules on")
        } else {
            XCTFail("rules on: no footer in the sheet")
        }
        app.terminate()
    }

    /// The new-idea sheet's email field.
    @MainActor
    private func sheetEmail(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["feedzzie.submit.email"]
    }

    /// Fails unless the new-idea sheet's footer sits at the sheet's foot,
    /// under its fields: its bottom near the screen's bottom (the home
    /// indicator and the form's own bottom margin under it), its top below
    /// `field`, the last one above it.
    @MainActor
    private func assertAtTheSheetsFoot(
        _ brand: XCUIElement,
        below field: XCUIElement,
        in app: XCUIApplication,
        _ context: String
    ) {
        let window = app.windows.firstMatch.frame
        XCTAssertLessThan(
            window.maxY - brand.frame.maxY, 140,
            "\(context): the footer \(brand.frame) is not at the sheet's foot (screen \(window))"
        )
        XCTAssertTrue(field.exists, "\(context): the field above the footer")
        if field.exists {
            XCTAssertGreaterThanOrEqual(
                brand.frame.minY, field.frame.maxY - 1,
                "\(context): the footer \(brand.frame) sits over \(field.frame)"
            )
        }
    }

    /// The roadmap scrolled to its end, with the footer.
    @MainActor
    private func captureRoadmapBranding(_ variant: Variant) {
        let app = launch(screen: "roadmap", variant)
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), "\(variant.name): the roadmap did not load")
        let brand = branding(in: app)
        scrollToTheEnd(app, until: brand)
        assertBranding(brand, in: app, label: brandingLabel(variant), "the roadmap, \(variant.name)")
        snapshot("marca-hoja-de-ruta-final-\(variant.name)")
        saveFrame(of: brand, as: "marca-hoja-de-ruta-final-\(variant.name)")
        app.terminate()
    }

    /// Opens the new-idea sheet from the board with its "+".
    @MainActor
    private func openTheNewIdeaSheet(_ app: XCUIApplication, _ context: String) {
        app.buttons["feedzzie.list.newIdea"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["feedzzie.submit.title"].waitForExistence(timeout: 5),
            "\(context): the new-idea sheet did not open"
        )
    }

    /// Swipes the new-idea sheet up until its footer shows and stops moving,
    /// and returns it: of the footers, the one that can be tapped (the board's,
    /// behind the sheet, cannot). `nil` when none shows.
    @MainActor
    private func scrollTheSheetToItsFooter(_ app: XCUIApplication) -> XCUIElement? {
        let footers = app.descendants(matching: .any).matching(identifier: "feedzzie.branding")
        func front() -> XCUIElement? {
            footers.allElementsBoundByIndex.first { $0.exists && $0.isHittable }
        }
        var previous = CGRect.null
        for _ in 0..<20 {
            if let footer = front() {
                if footer.frame == previous { return footer }
                previous = footer.frame
            }
            app.swipeUp(velocity: .fast)
            settle(0.8)
        }
        return front()
    }

    /// Notes where `element` sits on the screenshot `name`, in points
    /// (`x y width height`), as `<name>-marco`.
    @MainActor
    private func saveFrame(of element: XCUIElement, as name: String) {
        let frame = element.frame
        saveNote("\(name)-marco", "\(frame.minX) \(frame.minY) \(frame.width) \(frame.height)\n")
    }

    /// The footer: any element identified `feedzzie.branding`.
    @MainActor
    private func branding(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["feedzzie.branding"]
    }

    private func brandingLabel(_ variant: Variant) -> String {
        variant.language == "es" ? "Con tecnología de Feedzzie" : "Powered by Feedzzie"
    }

    /// Fails unless `brand` shows as the footer should: one button with the
    /// link trait that reads `label`, at least 44 pt tall and whole on the
    /// screen.
    @MainActor
    private func assertBranding(
        _ brand: XCUIElement,
        in app: XCUIApplication,
        label: String = "Powered by Feedzzie",
        _ context: String
    ) {
        XCTAssertTrue(brand.exists, "\(context): no footer")
        guard brand.exists else { return }
        XCTAssertEqual(brand.label, label, context)
        // A button with the link trait: XCTest types it a button, so the trait
        // is read from its accessibility traits.
        XCTAssertEqual(brand.elementType, .button, "\(context): the whole footer is one button")
        let traits = accessibilityTraits(of: brand)
        XCTAssertNotNil(traits, "\(context): XCTest read no traits for the footer")
        XCTAssertTrue(
            traits?.contains(.link) == true,
            "\(context): the footer has the link trait (traits \(String(describing: traits?.rawValue)))"
        )
        XCTAssertGreaterThanOrEqual(brand.frame.height, 44, "\(context): \(brand.frame)")
        XCTAssertTrue(
            app.windows.firstMatch.frame.contains(brand.frame),
            "\(context): the footer \(brand.frame) is cut by the screen"
        )
    }

    /// The accessibility traits XCTest reads for `element` (its snapshot's
    /// `traits`), or `nil` when it exposes none. Its element type names one
    /// trait only: a button that is also a link is typed `.button`.
    @MainActor
    private func accessibilityTraits(of element: XCUIElement) -> UIAccessibilityTraits? {
        guard let snapshot = (try? element.snapshot()) as? NSObject,
              snapshot.responds(to: NSSelectorFromString("traits")),
              let raw = snapshot.value(forKey: "traits") as? NSNumber
        else { return nil }
        return UIAccessibilityTraits(rawValue: raw.uint64Value)
    }

    /// A long pull down from the roadmap's upper part, past the point where
    /// it reloads.
    @MainActor
    private func pullTheRoadmap(in app: XCUIApplication) {
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: 0, dy: 560)),
            withVelocity: .slow,
            thenHoldForDuration: 0.2
        )
    }

    /// How long after the board's last load a pull to refresh sends nothing
    /// (`FZRefreshCooldown.interval` in the SDK).
    private let refreshCooldown: TimeInterval = 10

    /// When the board last finished a load, as this test saw it: when "All",
    /// which counts the demo's reloads, last changed.
    private var boardLoadedAt = Date.distantPast
    private var boardLoadedLabel = ""

    /// Notes when the board last finished a load: now, if "All" changed since
    /// the last note. A note taken late only makes the next wait longer.
    @MainActor
    private func noteTheBoardsLoad(_ all: XCUIElement) {
        let label = all.label
        guard label != boardLoadedLabel else { return }
        boardLoadedLabel = label
        boardLoadedAt = Date()
    }

    /// Waits until the board's last load is more than ten seconds old, so the
    /// next pull on the list reloads: within them a pull sends nothing
    /// (`testASecondQuickPull…`).
    @MainActor
    private func waitOutTheRefreshCooldown(_ all: XCUIElement) {
        noteTheBoardsLoad(all)
        let wait = boardLoadedAt.addingTimeInterval(refreshCooldown + 0.5).timeIntervalSinceNow
        if wait > 0 { settle(wait) }
    }

    /// Attaches `text` to the result bundle and, when the run passes
    /// `FZ_SCREENSHOT_DIR`, writes it there as `<name>.txt`.
    @MainActor
    private func saveNote(_ name: String, _ text: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["FZ_SCREENSHOT_DIR"] {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).txt")
            XCTAssertNoThrow(try text.write(to: url, atomically: true, encoding: .utf8), url.path)
        }
    }

    /// How long a reload takes in these tests (`FZ_DEMO_SLOW_RELOADS`).
    private let reloadSeconds: TimeInterval = 2

    /// The board as the Hazlo app shows it, with the five ideas of the
    /// recording, reloads that take `reloadSeconds`, and the demo noting
    /// what it sees of the row of tabs in a new file.
    private func reloadEnvironment(_ variant: Variant) -> [String: String] {
        tabsWatchPath = NSTemporaryDirectory() + "tabs-watch-\(UUID().uuidString).txt"
        tabsWatchLinesRead = 0
        return hazloSheetEnvironment(variant).merging([
            "FZ_DEMO_IDEAS": "5",
            "FZ_DEMO_SLOW_RELOADS": "\(reloadSeconds)",
            "FZ_DEMO_TABS_WATCH": tabsWatchPath,
        ]) { $1 }
    }

    /// Pulls the row of tabs and then the list, and fails if the row leaves
    /// its place during a reload or the first tab is out of its place in the
    /// second after a pull, and at the end saves the board. A pull that starts
    /// on the tabs need not reload, and nothing here reads the row while such
    /// a pull is under way: in a sheet the row can follow the sheet and return.
    @MainActor
    private func assertTheTabsHoldStill(screen: String, _ variant: Variant, environment: [String: String] = [:]) {
        let name = "\(screen)-\(variant.name)"
        let app = launch(screen: screen, variant, environment: reloadEnvironment(variant).merging(environment) { $1 })
        let all = app.buttons["feedzzie.list.tab.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 10), name)
        XCTAssertTrue(eventually(timeout: 10) { all.label.contains("(") }, "\(name): \(all.label)")
        noteTheBoardsLoad(all)
        // Every pull runs and is measured even after one fails, so the result
        // shows the whole walk.
        continueAfterFailure = true
        settle(1.5)
        let window = app.windows.firstMatch.frame
        let place = all.frame
        let origin = rowOrigin()
        XCTAssertTrue(window.contains(place), "\(name): the first tab \(place) is not whole on \(window)")

        for index in 1...3 {
            pullTheTabs(in: app)
            let context = "\(name), pull \(index) on the tabs"
            assertTheRowStayed(at: origin, moments: 0, context)
            assertHolds(all, at: place, on: window, for: 1, context)
        }
        for index in 1...3 {
            waitOutTheRefreshCooldown(all)
            let label = all.label
            pullTheList(in: app)
            assertHolds(
                all, at: place, on: window, rowAt: origin,
                throughAReloadThatChanges: all, from: label,
                "\(name), pull \(index) on the list"
            )
        }
        snapshot("pastillas-tras-las-recargas-\(name)")
        app.terminate()
    }

    /// The row of tabs.
    @MainActor
    private func tabRow(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["feedzzie.list.tabs"].firstMatch
    }

    /// A thumb pulling down from the middle of the row of tabs, drifting 40
    /// points to the left over 300, as in the recording.
    @MainActor
    private func pullTheTabs(in app: XCUIApplication) {
        let start = tabRow(in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: -40, dy: 300)),
            withVelocity: .slow,
            thenHoldForDuration: 0.2
        )
    }

    /// A long pull down from the list's upper part, past the point where it
    /// reloads on the screen and in a sheet.
    @MainActor
    private func pullTheList(in app: XCUIApplication) {
        let start = boardList(in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: 0, dy: 560)),
            withVelocity: .slow,
            thenHoldForDuration: 0.2
        )
    }

    /// Scrolls the row of tabs by hand, with no fling.
    @MainActor
    private func slideTheTabs(in app: XCUIApplication, by distance: CGFloat) {
        let start = tabRow(in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: distance, dy: 0)),
            withVelocity: .slow,
            thenHoldForDuration: 0.3
        )
    }

    /// Whether a tab at `frame` is still at `place`: it starts there, as tall,
    /// and ends on the screen. Its width follows its number.
    private func isTab(at frame: CGRect, stillAt place: CGRect, on screen: CGRect) -> Bool {
        abs(frame.minX - place.minX) <= 1 && abs(frame.minY - place.minY) <= 1
            && abs(frame.height - place.height) <= 1 && frame.maxX <= screen.maxX
    }

    /// Fails if `tab` leaves `place` at any look over the next `seconds`.
    @MainActor
    private func assertHolds(
        _ tab: XCUIElement,
        at place: CGRect,
        on screen: CGRect,
        for seconds: TimeInterval,
        _ context: String
    ) {
        var strays: [CGRect] = []
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            let frame = (try? tab.snapshot())?.frame ?? .null
            if !isTab(at: frame, stillAt: place, on: screen) { strays.append(frame) }
        } while Date() < deadline
        XCTAssertTrue(strays.isEmpty, "\(context): the tab left \(place) \(strays.count) times, at \(strays.prefix(4))")
    }

    /// Fails if the reload a pull started never ends (`signal`, a tab with
    /// the demo's count of reloads, keeps reading `label`), if the row left
    /// `origin` while it ran, or if `tab` is not at `place` after it.
    @MainActor
    private func assertHolds(
        _ tab: XCUIElement,
        at place: CGRect,
        on screen: CGRect,
        rowAt origin: CGPoint,
        throughAReloadThatChanges signal: XCUIElement,
        from label: String,
        _ context: String
    ) {
        XCTAssertTrue(eventually(timeout: reloadSeconds + 5) { signal.label != label }, "\(context): the reload never ended")
        assertTheRowStayed(at: origin, context)
        assertHolds(tab, at: place, on: screen, for: 1, "\(context), after the reload")
    }

    /// One moment of the row of tabs, as the demo noted it
    /// (`FZ_DEMO_TABS_WATCH`): where it draws its tabs, in the window, whether
    /// a reload ran, how many requests the demo's server had received, and how
    /// many pulls had reached a refresh control.
    private struct TabsMoment {
        let origin: CGPoint
        let isReloading: Bool
        let requests: Int
        let pulls: Int

        init?(line: Substring) {
            let fields = line.split(separator: " ").compactMap { Double($0) }
            guard fields.count == 5 else { return nil }
            origin = CGPoint(x: fields[0], y: fields[1])
            isReloading = fields[2] == 1
            requests = Int(fields[3])
            pulls = Int(fields[4])
        }
    }

    /// The file the demo notes the row in, and how much of it has been read.
    private var tabsWatchPath = ""
    private var tabsWatchLinesRead = 0

    /// The moments the demo noted since the last call.
    private func newTabsMoments() -> [TabsMoment] {
        let text = (try? String(contentsOfFile: tabsWatchPath, encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n")
        defer { tabsWatchLinesRead = lines.count }
        return lines.dropFirst(tabsWatchLinesRead).compactMap(TabsMoment.init(line:))
    }

    /// Where the row draws its tabs now, in the window.
    @MainActor
    private func rowOrigin() -> CGPoint {
        settle(0.2)
        return newTabsMoments().last?.origin ?? CGPoint(x: CGFloat.infinity, y: .infinity)
    }

    /// Fails if the row left `origin` at any moment of a reload since the last
    /// look, or if fewer than `moments` of a reload were noted: a pull that
    /// reloads nothing proves nothing. A test cannot look for itself: a
    /// gesture returns once the app is idle, about a second and a half after
    /// a reload has ended.
    @MainActor
    private func assertTheRowStayed(at origin: CGPoint, moments: Int = 10, _ context: String) {
        let during = newTabsMoments().filter(\.isReloading)
        XCTAssertGreaterThanOrEqual(during.count, moments, "\(context): only \(during.count) moments of a reload")
        let strays = during.filter { abs($0.origin.x - origin.x) > 1 || abs($0.origin.y - origin.y) > 1 }
        XCTAssertTrue(
            strays.isEmpty,
            "\(context): during the reload the row left \(origin) \(strays.count) of \(during.count) times, at \(strays.prefix(4).map(\.origin))"
        )
    }

    /// Drags the screen from `start` to `end` (fractions of its height) and
    /// holds there, so the list scrolls by that much without a fling.
    @MainActor
    private func drag(_ app: XCUIApplication, from start: CGFloat, to end: CGFloat) {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: start)).press(
            forDuration: 0.05,
            thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: end)),
            withVelocity: .slow,
            thenHoldForDuration: 0.3
        )
    }

    @MainActor
    private func settle(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}
