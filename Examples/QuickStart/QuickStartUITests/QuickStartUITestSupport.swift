import XCTest

/// What both QuickStart suites share: launching the app, its Settings screen,
/// waiting and screenshots.
extension XCTestCase {

    /// Launches the app in `language` with `environment` (see TestHooks.swift
    /// for the app's own variables).
    @MainActor
    func launchQuickStart(language: String = "en", environment: [String: String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = environment
        app.launchArguments = [
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", language == "es" ? "es_ES" : "en_US",
        ]
        app.launch()
        return app
    }

    /// Settings › Suggestions, the row that pushes the board.
    @MainActor
    func suggestions(in app: XCUIApplication) -> XCUIElement {
        app.buttons["quickstart.suggestions"]
    }

    /// Taps Settings › Suggestions and waits for the board's "+".
    @MainActor
    func openTheBoard(in app: XCUIApplication) {
        let suggestions = suggestions(in: app)
        XCTAssertTrue(suggestions.waitForExistence(timeout: 15), "Settings › Suggestions")
        suggestions.tap()
        XCTAssertTrue(app.buttons["feedzzie.list.newIdea"].waitForExistence(timeout: 30), "the board")
    }

    /// Goes back one screen with the bar's back button.
    @MainActor
    func goBack(in app: XCUIApplication) {
        let button = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(button.waitForExistence(timeout: 5), "a back button")
        button.tap()
    }

    @MainActor
    func eventually(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }

    @MainActor
    func waitForGone(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        eventually(timeout: timeout) { !element.exists }
    }

    /// Attaches a screenshot to the result bundle and, when the run passes
    /// `TEST_RUNNER_QUICKSTART_SCREENSHOT_DIR=<dir>` in xcodebuild's
    /// environment, saves it there as `<name>.png`.
    @MainActor
    func snapshot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["QUICKSTART_SCREENSHOT_DIR"] {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            XCTAssertNoThrow(try shot.pngRepresentation.write(to: url), url.path)
        }
    }
}
