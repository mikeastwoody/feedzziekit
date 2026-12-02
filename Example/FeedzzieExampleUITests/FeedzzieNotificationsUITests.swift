import XCTest

/// The board's bell and its "Notifications" screen (0.4.0), in the demo app.
///
/// A first launch starts fresh with two ideas the device voted on before this
/// version (`FZ_DEMO_VOTED`): "Dark mode" and "Watch app", both open. They are
/// followed silently from the status the board shows. A second launch keeps
/// the device's state and serves "Dark mode" as planned and "Watch app" as
/// closed (`FZ_DEMO_STATUS`): the first moved forward and makes one unread
/// notification; the second, only voted on, was declined and makes none.
///
/// Screenshots go to `FZ_SCREENSHOT_DIR` when the run passes it
/// (`TEST_RUNNER_FZ_SCREENSHOT_DIR=<dir> xcodebuild test …`) and are attached
/// to the result bundle either way.
final class FeedzzieNotificationsUITests: XCTestCase {

    private static let voted = "idea-dark-mode,idea-watch-app"
    private static let moved = "idea-dark-mode=planned,idea-watch-app=closed"

    @MainActor
    private func launch(
        fresh: Bool,
        language: String = "en",
        environment: [String: String] = [:],
        arguments: [String] = []
    ) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "FZ_DEMO_SCREEN": "list",
            "FZ_DEMO_FRESH": fresh ? "1" : "0",
            "FZ_DEMO_APPEARANCE": "light",
            "FZ_DEMO_VOTED": Self.voted,
        ].merging(environment) { $1 }
        app.launchArguments = [
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", language == "es" ? "es_ES" : "en_US",
        ] + arguments
        app.launch()
        return app
    }

    /// Follows the two voted ideas at "open", then relaunches with them moved.
    @MainActor
    private func launchWithOneIdeaMoved(
        language: String = "en",
        environment: [String: String] = [:],
        arguments: [String] = []
    ) -> XCUIApplication {
        let first = launch(fresh: true)
        XCTAssertTrue(first.buttons["feedzzie.list.newIdea"].waitForExistence(timeout: 15), "the board loaded")
        XCTAssertTrue(row("Dark mode", in: first).waitForExistence(timeout: 10), "the first page loaded")
        XCTAssertTrue(eventually(timeout: 5) { unread(bell(in: first)) == "" }, "nothing unread at first")
        first.terminate()
        return launch(
            fresh: false,
            language: language,
            environment: ["FZ_DEMO_STATUS": Self.moved].merging(environment) { $1 },
            arguments: arguments
        )
    }

    @MainActor
    private func bell(in app: XCUIApplication) -> XCUIElement {
        app.buttons["feedzzie.list.notifications"]
    }

    /// The bell's value: its unread count first ("1 unread"; from iOS 26 the
    /// bar's own badge says "1 item"), or "" with nothing unread.
    @MainActor
    private func unread(_ bell: XCUIElement) -> String {
        (bell.value as? String) ?? ""
    }

    @MainActor
    private func row(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    @MainActor
    private func eventually(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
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

    // MARK: - Tests

    /// A fresh device: the bell is there with nothing unread, and its screen
    /// says it has no notifications yet.
    @MainActor
    func testWithNothingFollowedTheScreenSaysSo() {
        let app = launch(fresh: true, environment: ["FZ_DEMO_VOTED": ""])
        let bell = bell(in: app)
        XCTAssertTrue(bell.waitForExistence(timeout: 15), "the bell in the board's bar")
        XCTAssertEqual(bell.label, "Notifications")
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(unread(bell), "", "no unread count")
        snapshot("board-bell-none-en")
        bell.tap()
        XCTAssertTrue(app.staticTexts["No notifications"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["We'll let you know here when an idea of yours or one you voted on moves forward."].exists)
        XCTAssertFalse(app.buttons["feedzzie.notifications.markAll"].exists, "nothing to mark")
        snapshot("notifications-empty-en")
    }

    /// The voted idea that moved forward shows once, unread, with its status
    /// and "You voted"; the voted one that was closed does not. Opening the
    /// screen marks nothing; the swipe action "Read" moves it to "Earlier"
    /// and the bell's count goes.
    @MainActor
    func testAVotedIdeaThatMovedOnIsUnreadUntilSwipedRead() {
        let app = launchWithOneIdeaMoved()
        let bell = bell(in: app)
        XCTAssertTrue(bell.waitForExistence(timeout: 15))
        XCTAssertTrue(eventually(timeout: 10) { unread(bell).hasPrefix("1 ") }, "bell value: \(String(describing: bell.value))")
        snapshot("board-bell-one-unread-en")

        bell.tap()
        let rows = app.buttons.matching(identifier: "feedzzie.notifications.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1, "only the idea that moved forward; a voted idea closed makes none")
        let line = rows.firstMatch
        XCTAssertTrue(line.label.hasPrefix("Unread, Dark mode, Planned, You voted"), line.label)
        XCTAssertTrue(app.staticTexts["New"].exists, "the New group")
        XCTAssertTrue(app.buttons["feedzzie.notifications.markAll"].exists)
        snapshot("notifications-new-en")

        // Opening the screen alone marks nothing.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(eventually { unread(bell).hasPrefix("1 ") }, "still unread after opening the screen")
        bell.tap()
        XCTAssertTrue(line.waitForExistence(timeout: 5))

        line.swipeLeft()
        let read = app.buttons.matching(NSPredicate(format: "label == %@", "Read")).firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 5), "the swipe action Read")
        read.tap()
        XCTAssertTrue(eventually { line.label.hasPrefix("Dark mode, Planned, You voted") }, line.label)
        XCTAssertTrue(app.staticTexts["Earlier"].waitForExistence(timeout: 5), "the Earlier group")
        XCTAssertFalse(app.staticTexts["New"].exists, "no New group left")
        XCTAssertTrue(app.staticTexts["Read notifications are kept on this device for 30 days."].exists, "the footer")
        snapshot("notifications-earlier-en")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(eventually { unread(bell) == "" }, "no unread count: \(String(describing: bell.value))")
    }

    /// With no network on the second launch nothing moved for the device:
    /// the saved copy makes no notification.
    @MainActor
    func testOfflineMakesNoFalseNotification() {
        let app = launchWithOneIdeaMoved(environment: ["FZ_DEMO_NETWORK": "offline"])
        let bell = bell(in: app)
        XCTAssertTrue(bell.waitForExistence(timeout: 15))
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10), "the saved copy")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertEqual(unread(bell), "", "no notification offline")
        bell.tap()
        XCTAssertTrue(app.staticTexts["No notifications"].waitForExistence(timeout: 5))
        snapshot("notifications-offline-en")
    }

    /// With `Feedzzie.config.ideaUpdates = .hide` the board has no bell.
    @MainActor
    func testTheSwitchOffHidesTheBell() {
        let app = launchWithOneIdeaMoved(environment: ["FZ_DEMO_IDEA_UPDATES": "hide"])
        XCTAssertTrue(app.buttons["feedzzie.list.newIdea"].waitForExistence(timeout: 15))
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertFalse(bell(in: app).exists, "no bell with the switch off")
        snapshot("board-switch-off-en")
    }

    /// In Spanish at the largest text size: the screen's names, the row's
    /// words, and "Marcar todo como leído" as an icon that keeps its name for
    /// VoiceOver, which marks the row read.
    @MainActor
    func testSpanishAtTheLargestSizeMarksAllRead() {
        let app = launchWithOneIdeaMoved(
            language: "es",
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        )
        let bell = bell(in: app)
        XCTAssertTrue(bell.waitForExistence(timeout: 15))
        XCTAssertEqual(bell.label, "Notificaciones")
        XCTAssertTrue(eventually(timeout: 10) { unread(bell).hasPrefix("1 ") }, "\(String(describing: bell.value))")
        bell.tap()
        let line = app.buttons["feedzzie.notifications.row"]
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        XCTAssertTrue(line.label.hasPrefix("Sin leer, Dark mode,"), line.label)
        XCTAssertTrue(line.label.contains("Votaste"), line.label)
        XCTAssertTrue(app.staticTexts["Nuevas"].exists)
        let markAll = app.buttons["feedzzie.notifications.markAll"]
        XCTAssertTrue(markAll.exists)
        XCTAssertEqual(markAll.label, "Marcar todo como leído")
        snapshot("notifications-new-es-axxxl")
        markAll.tap()
        XCTAssertTrue(eventually { line.label.hasPrefix("Dark mode,") }, line.label)
        XCTAssertTrue(app.staticTexts["Anteriores"].waitForExistence(timeout: 5))
        snapshot("notifications-earlier-es-axxxl")
    }

    /// Every request the board sends carries the SDK's version (the newest
    /// section of CHANGELOG.md), and no other value. The expected version is
    /// the SDK's own ``FZSDKVersion/current``: its source file is compiled
    /// into this target (`Example/project.yml`), so a new release needs no
    /// change here.
    @MainActor
    func testEveryRequestCarriesTheSDKVersion() throws {
        let log = NSTemporaryDirectory() + "headers-\(UUID().uuidString).txt"
        let app = launch(fresh: true, environment: ["FZ_DEMO_HEADER_LOG": log])
        XCTAssertTrue(row("Dark mode", in: app).waitForExistence(timeout: 15))
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let lines = try String(contentsOfFile: log, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertFalse(lines.isEmpty, "requests were noted")
        XCTAssertEqual(Set(lines), [FZSDKVersion.current], "\(lines)")
        let attachment = XCTAttachment(string: lines.joined(separator: "\n"))
        attachment.name = "sdk-version-headers"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["FZ_SCREENSHOT_DIR"] {
            try lines.joined(separator: "\n").write(toFile: directory + "/sdk-version-headers.txt", atomically: true, encoding: .utf8)
        }
    }
}
