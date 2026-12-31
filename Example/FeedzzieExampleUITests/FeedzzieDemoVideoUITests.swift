import XCTest

/// The taps of the "Native iOS SDK" video on Feedzzie's home page, shots 3
/// to 6, in the demo app with its mock server and paused so a viewer can read
/// each screen:
///
/// 3. The host's About screen (`FZ_DEMO_SCREEN=about`): a tap on "Suggestions".
/// 4. The board with its status tabs: a vote on the first row, whose count
///    goes up at once.
/// 5. "+", a title typed at a readable speed, "Submit".
/// 6. The person button, "My ideas": the new idea "In review" and the idea
///    merged into "Dark mode" (`FZ_DEMO_MY_IDEAS=video`, which seeds only that
///    one), held at the end.
///
/// It is not a check of the SDK: it runs only when the recording variable is
/// set, and skips otherwise. `scripts/ci-ios.sh` does not list it, so CI never
/// runs it. Each step waits on the element it needs; the pauses only hold the
/// screen for the viewer. `FZ_DEMO_VIDEO_PAUSE` (seconds, 2.5 by default)
/// sets them: each shot holds about two of them, plus the taps.
///
/// To record, on a simulator of your own (an iPhone 18 Pro, iOS 27), start the
/// recording, then the test; stop the recording with Ctrl-C when it ends:
///
///     xcrun simctl status_bar <udid> override --time 9:41 --batteryLevel 100 --cellularBars 4
///     xcrun simctl io <udid> recordVideo --codec h264 --force demo.mp4
///
///     TEST_RUNNER_FZ_RECORD_DEMO_VIDEO=1 xcodebuild test \
///         -project Example/FeedzzieExample.xcodeproj -scheme FeedzzieExample \
///         -destination 'id=<udid>' \
///         -only-testing:FeedzzieExampleUITests/FeedzzieDemoVideoUITests/testRecordNativeSDKDemo
///
/// The `TEST_RUNNER_` variables go before `xcodebuild`, in its environment:
/// written after it they become build settings and the test never sees them.
/// `TEST_RUNNER_FZ_DEMO_VIDEO_PAUSE=<seconds>` changes the pauses, and
/// `TEST_RUNNER_FZ_SCREENSHOT_DIR=<dir>` saves one screenshot per shot there.
final class FeedzzieDemoVideoUITests: XCTestCase {

    /// The variable that turns the test on.
    private static let recordVariable = "FZ_RECORD_DEMO_VIDEO"

    /// The title typed in shot 5.
    private static let newIdeaTitle = "Share lists with friends"

    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    /// How long each pause holds the screen, in seconds.
    private var pause: TimeInterval {
        environment["FZ_DEMO_VIDEO_PAUSE"].flatMap(TimeInterval.init) ?? 2.5
    }

    @MainActor
    func testRecordNativeSDKDemo() throws {
        try XCTSkipUnless(
            environment[Self.recordVariable] == "1",
            "records the SDK's demo video; runs only with \(Self.recordVariable)=1"
        )
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "FZ_DEMO_SCREEN": "about",
            "FZ_DEMO_FRESH": "1",
            "FZ_DEMO_APPEARANCE": "light",
            "FZ_DEMO_MY_IDEAS": "video",
            // The new idea awaits review, so "My ideas" shows it "In review".
            "FZ_DEMO_REVIEW": "on",
        ]
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        // 3. About, with the "Suggestions" row.
        let suggestions = app.descendants(matching: .any).matching(identifier: "demo.about.suggestions").firstMatch
        XCTAssertTrue(suggestions.waitForExistence(timeout: 15), "the About screen")
        hold()
        snapshot("demo-video-shot3-about")
        suggestions.tap()

        // 4. The board with its tabs: a vote on the first row.
        XCTAssertTrue(app.descendants(matching: .any)["feedzzie.list.tab.all"].waitForExistence(timeout: 15), "the tabs")
        let vote = app.buttons.matching(identifier: "feedzzie.voteButton").firstMatch
        XCTAssertTrue(vote.waitForExistence(timeout: 15), "a row's vote")
        hold()
        let before = vote.value as? String
        vote.tap()
        XCTAssertTrue(wait(vote, for: NSPredicate(format: "isSelected == true")), "the vote is cast")
        XCTAssertTrue(wait(vote, for: NSPredicate(format: "value != %@", before ?? "")), "the count goes up")
        snapshot("demo-video-shot4-board-voted")
        hold()

        // 5. "+", a title, "Submit".
        let plus = app.buttons["feedzzie.list.newIdea"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "the +")
        plus.tap()
        let title = app.descendants(matching: .any)["feedzzie.submit.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the new-idea form")
        title.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard")
        for character in Self.newIdeaTitle {
            title.typeText(String(character))
        }
        let submit = app.buttons["feedzzie.submit.confirm"]
        XCTAssertTrue(wait(submit, for: NSPredicate(format: "isEnabled == true")), "Submit is enabled")
        snapshot("demo-video-shot5-new-idea")
        hold()
        submit.tap()
        XCTAssertTrue(wait(title, for: NSPredicate(format: "exists == false")), "the sheet closes")
        XCTAssertTrue(
            app.descendants(matching: .any)["feedzzie.list.pendingRow"].waitForExistence(timeout: 5),
            "the board shows the idea in review"
        )
        hold()

        // 6. "My ideas": in review and merged into "Dark mode".
        let person = app.buttons["feedzzie.list.myIdeas"]
        XCTAssertTrue(person.waitForExistence(timeout: 5), "the person button")
        person.tap()
        XCTAssertTrue(app.descendants(matching: .any)["feedzzie.myIdeas.intro"].waitForExistence(timeout: 5), "My ideas")
        let sent = app.descendants(matching: .any)
            .matching(identifier: "feedzzie.myIdeas.row")
            .matching(NSPredicate(format: "label BEGINSWITH %@", Self.newIdeaTitle))
            .firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 10), "the new idea's row")
        XCTAssertTrue(wait(sent, for: NSPredicate(format: "label CONTAINS %@", "In review")), sent.label)
        let merged = app.descendants(matching: .any).matching(identifier: "feedzzie.myIdeas.mergedRow").firstMatch
        XCTAssertTrue(merged.waitForExistence(timeout: 10), "the merged idea's row")
        XCTAssertTrue(
            wait(merged, for: NSPredicate(format: "label CONTAINS %@", "Merged into “Dark mode”")),
            merged.label
        )
        snapshot("demo-video-shot6-my-ideas")
        XCTAssertEqual(
            app.descendants(matching: .any)
                .matching(NSPredicate(
                    format: "identifier IN %@",
                    ["feedzzie.myIdeas.row", "feedzzie.myIdeas.mergedRow", "feedzzie.myIdeas.unsentRow"]
                ))
                .count,
            2,
            "only the two rows of the script"
        )
        hold(times: 3)
    }

    // MARK: - Helpers

    /// Holds the screen for the viewer: never used to wait for the app.
    private func hold(times: Double = 1) {
        RunLoop.current.run(until: Date().addingTimeInterval(pause * times))
    }

    @MainActor
    private func wait(_ element: XCUIElement, for predicate: NSPredicate, timeout: TimeInterval = 10) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    @MainActor
    private func snapshot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = environment["FZ_SCREENSHOT_DIR"] {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            XCTAssertNoThrow(try shot.pngRepresentation.write(to: url), url.path)
        }
    }
}
