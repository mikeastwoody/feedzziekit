import XCTest

/// FeedzzieKit 0.3.5: a new status tab or order never empties the board, with
/// a server that takes as long as feedzzie.com (450 ms) or longer (2500 ms),
/// since an instant mock hides what the person sees while it answers
/// (`FZ_DEMO_SLOW_RELOADS`). The demo notes every request it receives
/// (`FZ_DEMO_REQUEST_LOG`), so a test can tell what a tap or a return sent.
///
/// - On the Hazlo app's board of five ideas, whose "All" fits one page: no
///   tab shows "Loading ideas…", and none sends a request. Until 0.3.4 each
///   tap emptied the list, showed the spinner for as long as the server took
///   and sent two reads. `testAWholeBoardChangesTabsWithNoLoadAt450ms` makes
///   the taps of the 0.3.0 recording `base030-pills-450`, in Spanish, and
///   saves when it made each one (`pastillas-450-toques`).
/// - On a board of 64 ideas (`FZ_DEMO_BOARD=long`): a tab with no idea known
///   shows the spinner on its first visit; "All" comes back at once; a tab
///   chosen far down the list starts at its top and asks for no second page;
///   coming back from an idea sends nothing; a tab that cannot load keeps its
///   own ideas with the notice, and one with none known says why, never with
///   another tab's ideas.
/// - FeedzzieKit 0.3.8, on that board: a tab found again within the minute
///   keeps its pages, and scrolling on asks for the page after them; coming
///   back from an idea after 61 s leaves the list where it was while its
///   first page loads again.
///
/// Screenshots, in English and Spanish, light and dark, of what looks
/// different from 0.3.4: a tab's ideas while its load is still on its way,
/// and a tab that cannot load with its ideas and the notice.
final class FeedzzieReloadUITests: XCTestCase {

    // MARK: - Launching

    private struct Variant {
        var language = "en"
        var appearance = "light"

        var name: String { "\(language)-\(appearance)" }
    }

    private static let variants = [
        Variant(language: "en", appearance: "light"),
        Variant(language: "en", appearance: "dark"),
        Variant(language: "es", appearance: "light"),
        Variant(language: "es", appearance: "dark"),
    ]

    /// The file the demo notes its requests in, for the app launched last.
    private var requestLogPath = ""

    @MainActor
    private func launch(_ variant: Variant = Variant(), environment: [String: String]) -> XCUIApplication {
        continueAfterFailure = false
        requestLogPath = NSTemporaryDirectory() + "requests-\(UUID().uuidString).txt"
        let app = XCUIApplication()
        app.launchEnvironment = [
            "FZ_DEMO_SCREEN": "list",
            "FZ_DEMO_FRESH": "1",
            "FZ_DEMO_APPEARANCE": variant.appearance,
            "FZ_DEMO_REQUEST_LOG": requestLogPath,
        ].merging(environment) { $1 }
        let locales = ["es": "es_ES"]
        app.launchArguments = [
            "-AppleLanguages", "(\(variant.language))",
            "-AppleLocale", locales[variant.language] ?? "en_US",
        ]
        app.launch()
        return app
    }

    /// The Hazlo app's board of five ideas, with reloads that take `seconds`.
    private func wholeBoard(_ seconds: TimeInterval) -> [String: String] {
        ["FZ_DEMO_CONTENT": "hazlo", "FZ_DEMO_IDEAS": "5", "FZ_DEMO_SLOW_RELOADS": "\(seconds)"]
    }

    /// The Hazlo app's ideas on that board, by language: the first open one,
    /// the one in progress and the planned one.
    private let hazlo = [
        "en": (open: "Export statistics as CSV", inProgress: "Habits every two weeks", planned: "Streak on the Lock Screen"),
        "es": (open: "Exportar las estadísticas en CSV", inProgress: "Hábitos cada dos semanas", planned: "Racha en la pantalla de bloqueo"),
    ]

    // MARK: - Helpers

    @MainActor
    private func tab(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["feedzzie.list.tab.\(id)"]
    }

    /// Taps the tab `id`, as the lab's recording did: first a sideways drag
    /// on the row of tabs brings it whole on screen when it is not, then a
    /// touch at its centre. XCUITest's own `tap()` can scroll the list first,
    /// which would move what a test looks at.
    @MainActor
    private func tapTab(_ id: String, in app: XCUIApplication) {
        let button = tab(id, in: app)
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no tab \(id)")
        for _ in 0..<3 {
            let screen = app.windows.firstMatch.frame
            let frame = button.frame
            let move: CGFloat
            if frame.maxX > screen.maxX - 8 {
                move = -(frame.maxX - screen.maxX + 40)
            } else if frame.minX < screen.minX + 8 {
                move = screen.minX + 40 - frame.minX
            } else {
                break
            }
            let start = element("feedzzie.list.tabs", in: app)
                .coordinate(withNormalizedOffset: CGVector(dx: move < 0 ? 0.8 : 0.2, dy: 0.5))
            start.press(
                forDuration: 0.05,
                thenDragTo: start.withOffset(CGVector(dx: move, dy: 0)),
                withVelocity: .slow,
                thenHoldForDuration: 0.3
            )
            settle(0.6)
        }
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// The board row of the idea titled `title`: its text reads as one
    /// element that starts with the title.
    @MainActor
    private func row(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    @MainActor
    private func loading(in app: XCUIApplication) -> XCUIElement {
        element("feedzzie.list.loading", in: app)
    }

    /// The requests the demo received, one line each.
    private var requests: [String] {
        ((try? String(contentsOfFile: requestLogPath, encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    /// The `GET /api/widget/ideas` among `lines`.
    private func ideasReads(_ lines: [String]) -> [String] {
        lines.filter { $0.hasPrefix("GET /api/widget/ideas?") }
    }

    /// Whether a request line asks for page `page`: its `page` parameter,
    /// not `per_page` (`per_page=20` holds the text "page=2").
    private func asksForPage(_ page: Int) -> (String) -> Bool {
        { line in
            let query = line.split(separator: "?", maxSplits: 1).dropFirst().first ?? ""
            return query.split(separator: "&").contains { $0 == "page=\(page)" }
        }
    }

    /// Polls `condition` for up to `timeout` seconds.
    @MainActor
    private func eventually(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return condition()
    }

    /// How many looks over the next `seconds` found "Loading ideas…" on the
    /// board.
    @MainActor
    private func loadsSeen(in app: XCUIApplication, for seconds: TimeInterval) -> Int {
        var seen = 0
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if loading(in: app).exists { seen += 1 }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        } while Date() < deadline
        return seen
    }

    @MainActor
    private func settle(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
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

    /// Attaches `text` and, when the run passes `FZ_SCREENSHOT_DIR`, writes
    /// it there as `<name>.txt`.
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

    // MARK: - A board whose "All" fits one page

    /// The taps of the 0.3.0 recording, `base030-pills-450`, on the Hazlo
    /// app's board in Spanish with a server that takes 450 ms: "Abiertas",
    /// "En curso", "Abiertas" again and "Todas", twice, three seconds apart.
    /// No tap shows "Loading ideas…" or sends a request, and each shows its
    /// tab's ideas. Saves when it made each tap, to line them up with a
    /// recording of the screen.
    @MainActor
    func testAWholeBoardChangesTabsWithNoLoadAt450ms() {
        let variant = Variant(language: "es", appearance: "light")
        let ideas = hazlo["es"]!
        let app = launch(variant, environment: wholeBoard(0.45))
        XCTAssertTrue(row(ideas.open, in: app).waitForExistence(timeout: 15), "the board did not load")
        continueAfterFailure = true
        settle(3)
        let readsBefore = ideasReads(requests)
        XCTAssertEqual(readsBefore.count, 1, "the board's first load: \(readsBefore)")

        var taps: [String] = []
        settle(1)
        for cycle in 1...2 {
            for (id, shows, hides) in [
                ("open", ideas.open, ideas.inProgress),
                ("in_progress", ideas.inProgress, ideas.open),
                ("open", ideas.open, ideas.inProgress),
                ("all", ideas.planned, ""),
            ] {
                let tabButton = tab(id, in: app)
                taps.append(String(format: "%.3f c%d:tap-%@", Date().timeIntervalSince1970, cycle, id))
                tapTab(id, in: app)
                let seen = loadsSeen(in: app, for: 3)
                XCTAssertEqual(seen, 0, "c\(cycle) \(id): \"Loading ideas…\" showed \(seen) times")
                XCTAssertTrue(tabButton.isSelected, "c\(cycle) \(id)")
                XCTAssertTrue(row(shows, in: app).exists, "c\(cycle) \(id): \(shows)")
                if !hides.isEmpty {
                    XCTAssertFalse(row(hides, in: app).exists, "c\(cycle) \(id): \(hides)")
                }
            }
        }
        let reads = ideasReads(requests)
        saveNote("pastillas-450-toques", taps.joined(separator: "\n") + "\nGET /ideas: \(reads.count)\n")
        XCTAssertEqual(reads, readsBefore, "no tab sent a request")
        app.terminate()
    }

    /// With a server that takes 2500 ms, a tab's ideas are on screen at once,
    /// and "Loading ideas…" never shows: the screenshot is taken half a
    /// second after the tap, while 0.3.4 still showed its spinner.
    @MainActor
    func testAWholeBoardChangesTabsWithNoLoadAt2500ms() {
        for variant in Self.variants {
            let ideas = hazlo[variant.language]!
            let app = launch(variant, environment: wholeBoard(2.5))
            XCTAssertTrue(row(ideas.open, in: app).waitForExistence(timeout: 15), "\(variant.name): the board did not load")
            continueAfterFailure = true
            settle(1.5)
            let readsBefore = ideasReads(requests)

            tapTab("planned", in: app)
            settle(0.5)
            XCTAssertTrue(row(ideas.planned, in: app).exists, "\(variant.name): the planned idea at once")
            XCTAssertFalse(row(ideas.open, in: app).exists, "\(variant.name): no open idea under Planned")
            XCTAssertFalse(loading(in: app).exists, "\(variant.name): no spinner")
            snapshot("pestana-al-momento-2500-\(variant.name)")
            XCTAssertEqual(loadsSeen(in: app, for: 3), 0, "\(variant.name): \"Loading ideas…\" showed")

            tapTab("all", in: app)
            XCTAssertEqual(loadsSeen(in: app, for: 3), 0, "\(variant.name): \"Loading ideas…\" showed on All")
            XCTAssertTrue(row(ideas.open, in: app).exists, variant.name)
            XCTAssertEqual(ideasReads(requests), readsBefore, "\(variant.name): no tab sent a request")
            app.terminate()
        }
    }

    // MARK: - A board of 64 ideas

    /// A first visit to "Shipped", far from the first page of "All", shows
    /// the spinner and then its ideas; "All" comes back at once; scrolled to
    /// its second page, "Open" starts at its top and asks for no second
    /// page; and coming back from an idea within the minute sends nothing.
    @MainActor
    func testALongBoardFirstVisitComingBackScrollingAndAReturn() {
        let app = launch(environment: [
            "FZ_DEMO_BOARD": "long",
            "FZ_DEMO_SLOW_RELOADS": "2.5",
        ])
        let first = row("Idea 01", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 15), "the board did not load")
        continueAfterFailure = true
        settle(1)

        // First visit: no shipped idea known yet.
        tapTab("shipped", in: app)
        XCTAssertTrue(loading(in: app).waitForExistence(timeout: 2), "the spinner on a first visit")
        XCTAssertTrue(row("Idea 55", in: app).waitForExistence(timeout: 8), "the shipped ideas")
        XCTAssertFalse(first.exists, "no open idea under Shipped")

        // Coming back: "All"'s ideas at once (from 0.3.8 with no request
        // within the minute; until 0.3.7 while it loaded again).
        tapTab("all", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 1), "All's ideas at once")
        XCTAssertEqual(loadsSeen(in: app, for: 3.2), 0, "\"Loading ideas…\" on All")

        // Scrolling down to the second page, then "Open".
        for _ in 0..<12 where !row("Idea 25", in: app).exists {
            app.swipeUp(velocity: .fast)
            settle(0.6)
        }
        XCTAssertTrue(row("Idea 25", in: app).exists, "the second page")
        // The fling ends, and with it any page it asked for.
        settle(1.5)
        let before = requests
        XCTAssertTrue(before.contains(where: asksForPage(2)), "scrolling asked for the second page: \(before)")
        let screen = app.windows.firstMatch.frame
        tapTab("open", in: app)
        XCTAssertTrue(
            eventually(timeout: 1.5) { first.exists && first.frame.minY < screen.midY },
            "Open starts at its top: \(first.frame)"
        )
        XCTAssertEqual(loadsSeen(in: app, for: 3.2), 0, "\"Loading ideas…\" on Open")
        let sent = Array(requests.dropFirst(before.count))
        XCTAssertEqual(ideasReads(sent).count, 1, "Open's first page, once: \(sent)")
        XCTAssertFalse(sent.contains(where: asksForPage(2)), "no second page after the tab: \(sent)")

        // An idea, and back within the minute.
        let shown = requests.count
        first.tap()
        XCTAssertTrue(element("feedzzie.detail.vote", in: app).waitForExistence(timeout: 5), "the idea opened")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        settle(3)
        let back = Array(requests.dropFirst(shown))
        XCTAssertTrue(ideasReads(back).isEmpty, "coming back sent nothing: \(back)")
        XCTAssertFalse(loading(in: app).exists)
        XCTAssertTrue(tab("open", in: app).isSelected)
        app.terminate()
    }

    /// The pages of "All" asked for among `lines`, in order.
    private func pagesOfAll(_ lines: [String]) -> [Int] {
        ideasReads(lines).filter { !$0.contains("status=") }.compactMap { line in
            let query = line.split(separator: "?", maxSplits: 1).dropFirst().first ?? ""
            return query.split(separator: "&").first { $0.hasPrefix("page=") }.flatMap { Int($0.dropFirst(5)) }
        }
    }

    /// 0.3.8: "All" scrolled to its second page, then "Shipped", then "All"
    /// again within the minute: its pages at once, with no request, from its
    /// top, and scrolling on asks for the page after the last one loaded
    /// (`page=3`), never one already loaded. Until 0.3.7 "All" loaded its
    /// first page again and kept it alone, so scrolling asked for `page=2`
    /// once more.
    @MainActor
    func testALongBoardTabFoundAgainScrollsOnToItsNextPage() {
        let app = launch(environment: ["FZ_DEMO_BOARD": "long"])
        let first = row("Idea 01", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 15), "the board did not load")
        continueAfterFailure = true
        settle(1)

        for _ in 0..<12 where !row("Idea 25", in: app).exists {
            app.swipeUp()
            settle(0.6)
        }
        XCTAssertTrue(row("Idea 25", in: app).exists, "the second page")
        settle(1.5)
        let loaded = pagesOfAll(requests).max() ?? 1
        XCTAssertGreaterThanOrEqual(loaded, 2, "scrolling asked for the second page: \(requests)")

        tapTab("shipped", in: app)
        XCTAssertTrue(row("Idea 55", in: app).waitForExistence(timeout: 8), "the shipped ideas")
        let before = requests.count
        let screen = app.windows.firstMatch.frame
        tapTab("all", in: app)
        XCTAssertTrue(
            eventually(timeout: 1.5) { first.exists && first.frame.minY < screen.midY },
            "All from its top: \(first.frame)"
        )
        settle(1)
        XCTAssertTrue(ideasReads(Array(requests.dropFirst(before))).isEmpty, "coming back sent nothing: \(requests.dropFirst(before))")

        let next = row(String(format: "Idea %02d", loaded * 20 + 1), in: app)
        for _ in 0..<20 where !next.exists {
            app.swipeUp()
            settle(0.6)
        }
        XCTAssertTrue(next.exists, "the first idea of page \(loaded + 1)")
        settle(1.5)
        let pages = pagesOfAll(Array(requests.dropFirst(before)))
        XCTAssertEqual(pages.first, loaded + 1, "the next page: \(pages)")
        XCTAssertFalse(pages.contains { $0 <= loaded }, "no page loaded before asked again: \(pages)")
        app.terminate()
    }

    /// 0.3.8: scrolled to the second page of "All", an idea opened and the
    /// board found again 61 s later: the row is where it was at once and
    /// after the first page, which loads again behind the rows (2.5 s), with
    /// no spinner; one read, of the first page, none of the second. Until
    /// 0.3.7 the list went back to its first page alone and the row was gone.
    @MainActor
    func testALongBoardComesBackFromAnIdeaAt61sWithNoJump() {
        let app = launch(environment: [
            "FZ_DEMO_BOARD": "long",
            "FZ_DEMO_SLOW_RELOADS": "2.5",
        ])
        XCTAssertTrue(row("Idea 01", in: app).waitForExistence(timeout: 15), "the board did not load")
        continueAfterFailure = true
        settle(1)

        // "Idea 30" in the middle of the screen, clear of the tabs.
        let idea = row("Idea 30", in: app)
        let screen = app.windows.firstMatch.frame
        for _ in 0..<16 {
            guard idea.exists else {
                app.swipeUp()
                settle(0.6)
                continue
            }
            let frame = idea.frame
            if frame.minY < screen.minY + screen.height * 0.3 {
                app.swipeDown(velocity: .slow)
            } else if frame.maxY > screen.maxY - screen.height * 0.25 {
                app.swipeUp(velocity: .slow)
            } else {
                break
            }
            settle(0.6)
        }
        XCTAssertTrue(idea.exists && idea.isHittable, "Idea 30, on the second page")
        settle(1.5)
        XCTAssertTrue(requests.contains(where: asksForPage(2)), "scrolling asked for the second page: \(requests)")
        let place = idea.frame
        let shown = requests.count

        idea.tap()
        XCTAssertTrue(element("feedzzie.detail.vote", in: app).waitForExistence(timeout: 5), "the idea opened")
        settle(61)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(idea.waitForExistence(timeout: 5), "the row at once")
        XCTAssertEqual(idea.frame.minY, place.minY, accuracy: 8, "where it was")
        XCTAssertEqual(loadsSeen(in: app, for: 4), 0, "\"Loading ideas…\" on coming back")
        XCTAssertTrue(idea.exists, "still there after the first page")
        XCTAssertEqual(idea.frame.minY, place.minY, accuracy: 8, "no jump")

        let back = ideasReads(Array(requests.dropFirst(shown)))
        XCTAssertEqual(back.count, 1, "one read: \(back)")
        XCTAssertTrue(back.allSatisfy(asksForPage(1)), "of the first page: \(back)")
        XCTAssertTrue(tab("all", in: app).isSelected)
        app.terminate()
    }

    /// Every load after the first loses its connection: "Open", whose ideas
    /// the board knows, keeps them with the notice and "Try again"; "Shipped",
    /// with none known, says why in place of its rows, with no idea of
    /// another tab.
    @MainActor
    func testALongBoardTabThatCannotLoad() {
        for variant in Self.variants {
            let app = launch(variant, environment: [
                "FZ_DEMO_BOARD": "long",
                "FZ_DEMO_NETWORK": "lost-after-first",
            ])
            let first = row("Idea 01", in: app)
            XCTAssertTrue(first.waitForExistence(timeout: 15), "\(variant.name): the board did not load")
            continueAfterFailure = true
            settle(1)

            tapTab("open", in: app)
            XCTAssertTrue(element("feedzzie.list.loadNotice", in: app).waitForExistence(timeout: 10), "\(variant.name): the notice")
            XCTAssertTrue(first.exists, "\(variant.name): the open ideas stay")
            XCTAssertFalse(element("feedzzie.list.loadError", in: app).exists, variant.name)
            settle(1)
            snapshot("pestana-con-ideas-y-aviso-\(variant.name)")

            tapTab("shipped", in: app)
            XCTAssertTrue(element("feedzzie.list.loadError", in: app).waitForExistence(timeout: 10), "\(variant.name): the failure")
            XCTAssertTrue(app.buttons["feedzzie.list.retry"].exists, "\(variant.name): Try again")
            XCTAssertFalse(first.exists, "\(variant.name): no open idea under Shipped")
            settle(1)
            snapshot("pestana-sin-ideas-fallo-\(variant.name)")
            app.terminate()
        }
    }
}
