import XCTest

/// "My ideas" with ideas the team merged into another (0.4.2), in the demo
/// app (`FZ_DEMO_MY_IDEAS=merged`). The demo server answers
/// `GET /api/widget/ideas/status` as feedzzie.com does for a merged idea,
/// `{ id, status: "gone", merged_into: <main id> }`:
/// - "Night theme for the app" was merged into the board's "Dark mode";
/// - "Calmer colors" was merged into an idea the board does not list;
/// - "An idea with personal data" is gone with `merged_into: null`.
///
/// Screenshots go to `FZ_SCREENSHOT_DIR` when the run passes it.
final class FeedzzieMergedIdeasUITests: XCTestCase {

    @MainActor
    private func launch(language: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "FZ_DEMO_SCREEN": "list",
            "FZ_DEMO_FRESH": "1",
            "FZ_DEMO_APPEARANCE": "light",
            "FZ_DEMO_MY_IDEAS": "merged",
        ]
        app.launchArguments = [
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", language == "es" ? "es_ES" : "en_US",
        ]
        app.launch()
        return app
    }

    @MainActor
    private func row(_ title: String, identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: identifier)
            .matching(NSPredicate(format: "label BEGINSWITH %@", title))
            .firstMatch
    }

    @MainActor
    private func rowsShown(in app: XCUIApplication) -> String {
        let rows = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "feedzzie.myIdeas."))
        return "rows: \(rows.allElementsBoundByIndex.map { "\($0.identifier)=\($0.label)" })"
    }

    @MainActor
    private func openMyIdeas(_ app: XCUIApplication) {
        let open = app.buttons["feedzzie.list.myIdeas"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        XCTAssertTrue(app.descendants(matching: .any)["feedzzie.myIdeas.intro"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func eventually(timeout: TimeInterval = 8, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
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

    /// The merged idea reads «Merged into “Dark mode”» with the "Merged"
    /// badge and opens "Dark mode"'s detail; one merged into an idea the
    /// board does not list reads "Merged into another idea" and opens
    /// nothing; one gone with `merged_into: null` stays "Not published".
    @MainActor
    func testAMergedIdeaNamesItsMainIdeaAndOpensIt() {
        let app = launch(language: "en")
        openMyIdeas(app)

        let merged = row("Night theme for the app", identifier: "feedzzie.myIdeas.mergedRow", in: app)
        XCTAssertTrue(merged.waitForExistence(timeout: 10), rowsShown(in: app))
        XCTAssertTrue(eventually { merged.label.contains("Merged into “Dark mode”") }, merged.label)
        XCTAssertFalse(merged.label.contains("Not published"), merged.label)

        let hidden = row("Calmer colors", identifier: "feedzzie.myIdeas.row", in: app)
        XCTAssertTrue(hidden.waitForExistence(timeout: 5), rowsShown(in: app))
        XCTAssertTrue(hidden.label.contains("Merged into another idea"), hidden.label)
        XCTAssertFalse(hidden.label.contains("“”"), hidden.label)
        XCTAssertFalse(hidden.label.contains("Not published"), hidden.label)

        let rejected = row("An idea with personal data", identifier: "feedzzie.myIdeas.row", in: app)
        XCTAssertTrue(rejected.waitForExistence(timeout: 5), rowsShown(in: app))
        XCTAssertTrue(rejected.label.contains("Not published"), rejected.label)
        XCTAssertFalse(rejected.label.contains("Merged"), rejected.label)

        XCTAssertEqual(
            app.descendants(matching: .any).matching(identifier: "feedzzie.myIdeas.mergedRow").count, 1,
            "only the row whose main idea the board lists opens; \(rowsShown(in: app))"
        )
        XCTAssertFalse(app.alerts.firstMatch.exists)
        snapshot("my-ideas-merged-en")

        // Tapping a row that opens nothing stays on "My ideas".
        hidden.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertFalse(app.descendants(matching: .any)["feedzzie.detail"].exists, "the hidden-main row opens nothing")

        merged.tap()
        let detail = app.descendants(matching: .any)["feedzzie.detail"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5), "the main idea's detail")
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Dark mode")).firstMatch.exists
                || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Dark mode")).firstMatch.exists,
            "the detail is Dark mode's"
        )
        XCTAssertFalse(
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Night theme")).firstMatch.exists,
            "not the merged idea's own"
        )
        snapshot("my-ideas-merged-opened-detail-en")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(merged.waitForExistence(timeout: 5), "back on My ideas")
    }

    /// In Spanish: «Fusionada con «Dark mode»» and the "Fusionada" badge.
    @MainActor
    func testAMergedIdeaInSpanish() {
        let app = launch(language: "es")
        openMyIdeas(app)
        let merged = row("Tema nocturno para la app", identifier: "feedzzie.myIdeas.mergedRow", in: app)
        XCTAssertTrue(merged.waitForExistence(timeout: 10), rowsShown(in: app))
        XCTAssertTrue(eventually { merged.label.contains("Fusionada con «Dark mode»") }, merged.label)
        let hidden = row("Colores más tranquilos", identifier: "feedzzie.myIdeas.row", in: app)
        XCTAssertTrue(hidden.label.contains("Fusionada con otra idea"), hidden.label)
        snapshot("my-ideas-merged-es")
    }
}
