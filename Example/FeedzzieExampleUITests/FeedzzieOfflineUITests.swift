import UIKit
import XCTest

/// FeedzzieKit 0.3.4 in the demo app: the board never opens blank because the
/// server does not answer. A first launch loads the board, which keeps its
/// copy; a later launch with no network (`FZ_DEMO_NETWORK=offline`) or a
/// server so slow it times out (`FZ_DEMO_NETWORK=slow-timeout`) shows that copy
/// under "Not available right now" with "Try again", takes a vote and an idea
/// with no alert, and "My ideas" shows the idea waiting to send. The next
/// launch with the network sends them. Real waits, not instant stubs: the slow
/// launch shows its spinner for seconds before the copy.
///
/// `testOfflineScreenshots` saves the board with its copy and its notice, the
/// board with no copy (`FZ_DEMO_NETWORK=down`, a 503 to everything), and "My
/// ideas" with an idea waiting and one refused (`FZ_DEMO_POST_IDEA`), in light,
/// dark and at the largest text size, plus a Spanish board, to
/// `FZ_SCREENSHOT_DIR` when the run passes it.
final class FeedzzieOfflineUITests: XCTestCase {

    // MARK: - Launching

    private struct Variant {
        var language = "en"
        var appearance = "light"
        var largeText = false

        var name: String {
            "\(language)-\(appearance)" + (largeText ? "-ax5" : "")
        }
    }

    /// Launches the demo's board. `fresh` empties the SDK's suite first, as a
    /// new install; without it the launch finds what the last one kept.
    @MainActor
    private func launch(
        _ variant: Variant = Variant(),
        fresh: Bool,
        environment: [String: String] = [:]
    ) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "FZ_DEMO_SCREEN": "list",
            "FZ_DEMO_FRESH": fresh ? "1" : "0",
            "FZ_DEMO_APPEARANCE": variant.appearance,
        ].merging(environment) { $1 }
        let locales = ["es": "es_ES"]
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

    /// A first launch with the network: the board loads and keeps its copy.
    @MainActor
    private func loadTheBoardOnce(_ variant: Variant = Variant(), environment: [String: String] = [:]) {
        let app = launch(variant, fresh: true, environment: environment)
        XCTAssertTrue(app.descendants(matching: .any)["feedzzie.list.row"].firstMatch.waitForExistence(timeout: 10))
        app.terminate()
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor
    private func text(beginningWith prefix: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// The row of "My ideas" with `identifier` whose words include `words`:
    /// a row reads as one element, its label inside it.
    @MainActor
    private func myIdeasRow(_ identifier: String, saying words: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: identifier)
            .matching(NSPredicate(format: "label CONTAINS %@", words))
            .firstMatch
    }

    @MainActor
    private func waitForGone(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    @MainActor
    private func waitUntilSelected(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Sends `title` from the board's "+".
    @MainActor
    private func sendIdea(_ title: String, in app: XCUIApplication) {
        let suggest = app.buttons["feedzzie.list.newIdea"]
        XCTAssertTrue(suggest.waitForExistence(timeout: 5))
        suggest.tap()
        let field = element("feedzzie.submit.title", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(title)
        app.buttons["feedzzie.submit.confirm"].tap()
        XCTAssertTrue(waitForGone(field, timeout: 10), "the sheet closes")
    }

    @MainActor
    private func openMyIdeas(_ app: XCUIApplication) {
        let open = app.buttons["feedzzie.list.myIdeas"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(element("feedzzie.myIdeas.intro", in: app).waitForExistence(timeout: 5))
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

    // MARK: - No network

    /// With no network, the board shows the ideas it last loaded under "Not
    /// available right now" with "Try again", and no alert. A vote stays cast
    /// and an idea closes the sheet saying it will be sent, both with no
    /// alert; "My ideas" shows the idea waiting. The next launch with the
    /// network sends them: the idea is then among the ideas sent, and waits
    /// no more.
    @MainActor
    func testWithNoNetworkTheBoardShowsItsCopyAndKeepsAVoteAndAnIdea() {
        loadTheBoardOnce()

        let offline = launch(fresh: false, environment: ["FZ_DEMO_NETWORK": "offline"])
        let notice = element("feedzzie.list.savedCopyNotice", in: offline)
        XCTAssertTrue(notice.waitForExistence(timeout: 15), "the copy's notice")
        XCTAssertTrue(text(beginningWith: "Not available right now. Ideas from ", in: offline).exists)
        XCTAssertTrue(element("feedzzie.list.savedCopyNotice.retry", in: offline).exists, "Try again")
        XCTAssertTrue(text(beginningWith: "Dark mode", in: offline).exists, "the copy's rows")
        XCTAssertFalse(element("feedzzie.list.loadError", in: offline).exists, "not the failure state")
        XCTAssertFalse(offline.alerts.firstMatch.exists)

        let vote = offline.buttons["feedzzie.voteButton"].firstMatch
        XCTAssertTrue(vote.waitForExistence(timeout: 5))
        vote.tap()
        XCTAssertTrue(waitUntilSelected(vote), "it stays cast")
        XCTAssertFalse(offline.alerts.firstMatch.waitForExistence(timeout: 2), "no alert for a vote with no answer")

        sendIdea("Offline reminders", in: offline)
        XCTAssertTrue(text(beginningWith: "Saved. It will be sent when the board is available.", in: offline)
            .waitForExistence(timeout: 5))
        XCTAssertFalse(offline.alerts.firstMatch.exists, "no alert for an idea with no answer")

        openMyIdeas(offline)
        let waiting = element("feedzzie.myIdeas.unsentRow", in: offline)
        XCTAssertTrue(waiting.waitForExistence(timeout: 5))
        XCTAssertTrue(waiting.label.contains("Offline reminders"), waiting.label)
        XCTAssertTrue(waiting.label.contains("Saved today"), waiting.label)
        XCTAssertTrue(waiting.label.contains("Waiting to send"), waiting.label)
        offline.terminate()

        let online = launch(fresh: false)
        XCTAssertTrue(element("feedzzie.list.row", in: online).waitForExistence(timeout: 10))
        XCTAssertFalse(element("feedzzie.list.savedCopyNotice", in: online).exists, "the server's ideas")
        openMyIdeas(online)
        let sent = myIdeasRow("feedzzie.myIdeas.row", saying: "Offline reminders", in: online)
        XCTAssertTrue(sent.waitForExistence(timeout: 10), "sent, and in My ideas as an idea the server has")
        XCTAssertFalse(element("feedzzie.myIdeas.unsentRow", in: online).exists, "nothing waits any more")
        XCTAssertFalse(online.alerts.firstMatch.exists)
    }

    // MARK: - A slow server

    /// A server so slow that the list times out: the board shows its
    /// spinner for those seconds, not the copy and not an empty board, and
    /// then the copy with its notice and "Try again".
    @MainActor
    func testWithASlowServerTheBoardWaitsThenShowsItsCopy() {
        loadTheBoardOnce()

        let app = launch(fresh: false, environment: ["FZ_DEMO_NETWORK": "slow-timeout", "FZ_DEMO_SLOW_SECONDS": "4"])
        let loading = element("feedzzie.list.loading", in: app)
        XCTAssertTrue(loading.waitForExistence(timeout: 3), "the spinner while the server is slow")
        let notice = element("feedzzie.list.savedCopyNotice", in: app)
        XCTAssertFalse(notice.exists, "no copy before the load fails")
        XCTAssertFalse(element("feedzzie.list.row", in: app).exists, "no rows before the load fails")

        XCTAssertTrue(notice.waitForExistence(timeout: 15), "the copy once it times out")
        XCTAssertTrue(waitForGone(loading))
        XCTAssertTrue(text(beginningWith: "Dark mode", in: app).exists)
        XCTAssertTrue(element("feedzzie.list.savedCopyNotice.retry", in: app).exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    // MARK: - No copy, at the largest text size

    /// A board with no copy whose server answers 503, at the largest text
    /// size: at the list's end, "Try again" shows whole above the "+", as the
    /// README promises for a board that cannot load. Saves
    /// `offline-board-nocopy-en-light-ax5-end`.
    @MainActor
    func testWithNoCopyAtTheLargestSizeTryAgainEndsAboveThePlus() {
        let app = launch(Variant(largeText: true), fresh: true, environment: ["FZ_DEMO_NETWORK": "down"])
        XCTAssertTrue(element("feedzzie.list.loadError", in: app).waitForExistence(timeout: 15))
        let retry = app.buttons["feedzzie.list.retry"]
        let plus = app.buttons["feedzzie.list.newIdea"]
        XCTAssertTrue(retry.exists)
        XCTAssertTrue(plus.exists)
        // Three swipes reach the end of a list this short; then let it settle.
        for _ in 0..<3 {
            app.swipeUp(velocity: .fast)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        snapshot("offline-board-nocopy-en-light-ax5-end")
        XCTAssertTrue(retry.isHittable, "Try again shows")
        XCTAssertLessThanOrEqual(retry.frame.maxY, plus.frame.minY + 1, "Try again \(retry.frame) ends under the + \(plus.frame)")
    }

    // MARK: - Screenshots

    /// The board with its copy and its notice, the board with no copy, and
    /// "My ideas" with an idea waiting and one refused, in light, dark and at
    /// the largest text size; and a Spanish board with its copy.
    @MainActor
    func testOfflineScreenshots() {
        // The board's copy, then an idea refused when it is sent again (410)
        // and one that gets a 503 and waits.
        loadTheBoardOnce()
        let first = launch(fresh: false, environment: ["FZ_DEMO_NETWORK": "offline"])
        XCTAssertTrue(element("feedzzie.list.savedCopyNotice", in: first).waitForExistence(timeout: 15))
        sendIdea("An idea with personal data", in: first)
        first.terminate()
        let second = launch(fresh: false, environment: ["FZ_DEMO_POST_IDEA": "410,503"])
        XCTAssertTrue(element("feedzzie.list.row", in: second).waitForExistence(timeout: 10))
        openMyIdeas(second)
        XCTAssertTrue(
            myIdeasRow("feedzzie.myIdeas.unsentRow", saying: "Not sent", in: second).waitForExistence(timeout: 10),
            "refused when sent again"
        )
        second.navigationBars.buttons.element(boundBy: 0).tap()
        sendIdea("A reminder that fits my schedule", in: second)
        second.terminate()

        for variant in [Variant(), Variant(appearance: "dark"), Variant(largeText: true)] {
            let app = launch(variant, fresh: false, environment: ["FZ_DEMO_NETWORK": "offline"])
            XCTAssertTrue(element("feedzzie.list.savedCopyNotice", in: app).waitForExistence(timeout: 15), variant.name)
            snapshot("offline-board-copy-\(variant.name)")
            openMyIdeas(app)
            XCTAssertTrue(
                myIdeasRow("feedzzie.myIdeas.unsentRow", saying: "Waiting to send", in: app).waitForExistence(timeout: 5),
                variant.name
            )
            XCTAssertTrue(myIdeasRow("feedzzie.myIdeas.unsentRow", saying: "Not sent", in: app).exists, variant.name)
            snapshot("offline-myideas-\(variant.name)")
            if variant.largeText {
                // At the largest size the refused idea is below the fold.
                app.swipeUp()
                XCTAssertTrue(myIdeasRow("feedzzie.myIdeas.unsentRow", saying: "Not sent", in: app).isHittable, variant.name)
                snapshot("offline-myideas-\(variant.name)-end")
            }
            app.terminate()
        }

        for variant in [Variant(), Variant(appearance: "dark"), Variant(largeText: true)] {
            let app = launch(variant, fresh: true, environment: ["FZ_DEMO_NETWORK": "down"])
            let failure = element("feedzzie.list.loadError", in: app)
            XCTAssertTrue(failure.waitForExistence(timeout: 15), variant.name)
            XCTAssertTrue(text(beginningWith: "The board isn’t available right now.", in: app).exists, variant.name)
            snapshot("offline-board-nocopy-\(variant.name)")
            app.terminate()
        }

        let spanish = Variant(language: "es")
        loadTheBoardOnce(spanish, environment: ["FZ_DEMO_CONTENT": "hazlo"])
        let app = launch(spanish, fresh: false, environment: ["FZ_DEMO_NETWORK": "offline", "FZ_DEMO_CONTENT": "hazlo"])
        XCTAssertTrue(element("feedzzie.list.savedCopyNotice", in: app).waitForExistence(timeout: 15))
        XCTAssertTrue(text(beginningWith: "No disponible ahora. Ideas del ", in: app).exists)
        snapshot("offline-board-copy-\(spanish.name)")
        app.terminate()
    }

    // MARK: - The end of the list at the largest text size

    /// Swipes the board up until its branding footer, its last row, stops
    /// moving: the end of the list. At most 25 swipes.
    @MainActor
    private func scrollToTheEnd(_ app: XCUIApplication) -> XCUIElement {
        let footer = app.descendants(matching: .any)["feedzzie.branding"].firstMatch
        var previous = CGRect.null
        for _ in 0..<25 {
            app.swipeUp(velocity: .fast)
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            guard footer.exists else { continue }
            if footer.frame == previous { break }
            previous = footer.frame
        }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        return footer
    }

    /// At the list's end nothing is under the "+": the branding footer, the
    /// last thing in the list, ends above it.
    @MainActor
    private func assertTheEndShowsAboveThePlus(_ app: XCUIApplication, _ context: String) {
        let footer = scrollToTheEnd(app)
        let plus = app.buttons["feedzzie.list.newIdea"]
        XCTAssertTrue(footer.exists, "\(context): the list's end")
        XCTAssertTrue(plus.exists, "\(context): the +")
        XCTAssertLessThanOrEqual(footer.frame.maxY, plus.frame.minY + 1, "\(context): \(footer.frame) ends under the + \(plus.frame)")
    }

    /// The board with its copy at the largest text size, in English and
    /// Spanish, light and dark, at its top (the notice a rounded rectangle,
    /// "Try again" under its words) and at its end, where nothing is under
    /// the "+"; and the board with no copy in Spanish, light and at the
    /// largest size, at its end too.
    @MainActor
    func testOfflineLargestSizeScreenshots() {
        for language in ["en", "es"] {
            let content = language == "es" ? ["FZ_DEMO_CONTENT": "hazlo"] : [:]
            loadTheBoardOnce(Variant(language: language), environment: content)
            for variant in [Variant(language: language, largeText: true), Variant(language: language, appearance: "dark", largeText: true)] {
                let app = launch(variant, fresh: false, environment: content.merging(["FZ_DEMO_NETWORK": "offline"]) { $1 })
                XCTAssertTrue(element("feedzzie.list.savedCopyNotice", in: app).waitForExistence(timeout: 15), variant.name)
                snapshot("offline-board-copy-\(variant.name)")
                if variant.appearance == "light" {
                    assertTheEndShowsAboveThePlus(app, "copy \(variant.name)")
                    snapshot("offline-board-copy-\(variant.name)-end")
                }
                app.terminate()
            }
        }

        for variant in [Variant(language: "es"), Variant(language: "es", largeText: true)] {
            let app = launch(variant, fresh: true, environment: ["FZ_DEMO_NETWORK": "down"])
            XCTAssertTrue(element("feedzzie.list.loadError", in: app).waitForExistence(timeout: 15), variant.name)
            XCTAssertTrue(text(beginningWith: "El tablero no está disponible ahora.", in: app).exists, variant.name)
            snapshot("offline-board-nocopy-\(variant.name)")
            if variant.largeText {
                assertTheEndShowsAboveThePlus(app, "no copy \(variant.name)")
                XCTAssertLessThanOrEqual(
                    app.buttons["feedzzie.list.retry"].frame.maxY,
                    app.buttons["feedzzie.list.newIdea"].frame.minY + 1,
                    "Intentar de nuevo above the +"
                )
                snapshot("offline-board-nocopy-\(variant.name)-end")
            }
            app.terminate()
        }
    }
}
