#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import Feedzzie

/// Renders "Notifications" on macOS, with no simulator, in light and dark, to
/// PNGs in the directory `FZ_SHOTS_DIR` names (pass it to `xcodebuild test`
/// as `TEST_RUNNER_FZ_SHOTS_DIR`, and the language with `-testLanguage`):
/// the screen with its two groups, and with none. Without it the test renders
/// nothing and passes: it is a tool for reviewing the screen, not a check.
///
/// The board loads from a fake server on a device that follows five ideas
/// from before they moved: three changes stay unread (an idea the user sent
/// that shipped, one they voted on now in progress, one they sent found
/// unlikely to build) and two are read (one voted on now planned, one sent
/// and closed). It is drawn in an off-screen window with
/// `cacheDisplay(in:to:)`, as `NewIdeaFormShots` draws the form; the bar and
/// its bell are the system's, and show only in the app.
final class IdeaUpdatesShots: XCTestCase {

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
            Feedzzie.reset()
        }
        super.tearDown()
    }

    /// The board's ideas in each language: id, title, status, votes.
    private static let samples: [String: [(String, String, String, Int)]] = [
        "en": [
            ("icons", "More icons for habits", "shipped", 42),
            ("biweekly", "Habits every two weeks", "in_progress", 31),
            ("photos", "Notes with photos", "unlikely_to_build", 18),
            ("csv", "Export statistics to CSV", "planned", 12),
            ("widgets", "Widgets on the lock screen", "closed", 7),
        ],
        "es": [
            ("icons", "Más iconos para los hábitos", "shipped", 42),
            ("biweekly", "Hábitos cada dos semanas", "in_progress", 31),
            ("photos", "Notas con fotos", "unlikely_to_build", 18),
            ("csv", "Exportar las estadísticas en CSV", "planned", 12),
            ("widgets", "Widgets en la pantalla bloqueada", "closed", 7),
        ],
    ]

    private static let now = Date(timeIntervalSince1970: 1_795_700_000)

    @MainActor
    func testRenderTheNotificationsWhenAsked() throws {
        guard let directory = ProcessInfo.processInfo.environment["FZ_SHOTS_DIR"], !directory.isEmpty else { return }
        let language = Bundle.module.preferredLocalizations.first ?? "en"
        let sample = try XCTUnwrap(Self.samples[language], "no sample ideas for \(language)")
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)

        let page = Self.page(sample)
        state.respond { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/votes/batch") {
                return .json(statusCode: 200, string: #"{ "votes": {} }"#)
            }
            if path.hasSuffix("/ideas"), request.httpMethod == "GET" {
                return .json(statusCode: 200, string: page)
            }
            return .json(statusCode: 200, string: "{}")
        }
        _ = NSApplication.shared
        let tint = Color(red: 0x37 / 255, green: 0x7A / 255, blue: 0x61 / 255)
        for dark in [false, true] {
            let board = makeBoard()
            XCTAssertEqual(board.unreadNotificationsCount, 3)
            XCTAssertEqual(board.notifications.count, 5)
            let both = NavigationStack { FZNotificationsView(board: board, tint: tint, now: { Self.now }) }
            try render(both, dark: dark, to: URL(fileURLWithPath: "\(directory)/\(language)-notifications-\(dark ? "dark" : "light").png"))

            let empty = NavigationStack { FZNotificationsView(board: makeBoard(following: false), tint: tint, now: { Self.now }) }
            try render(empty, dark: dark, to: URL(fileURLWithPath: "\(directory)/\(language)-notifications-empty-\(dark ? "dark" : "light").png"))
        }
    }

    /// A board loaded from the fake server, on a device that follows the
    /// five ideas from before they moved, the two oldest changes read; or,
    /// with `following` false, none.
    @MainActor
    private func makeBoard(following: Bool = true) -> FeedbackListVM {
        let moderation = BoardModerationStore(defaults: nil)
        var clock = Self.now.addingTimeInterval(-12 * 24 * 3600)
        let store = IdeaUpdateStore(defaults: nil, now: { clock })
        store.recordBaselineTaken()
        let reader = FZIdeaUpdatesReader(
            store: store,
            sent: SentIdeaStore(defaults: nil),
            pending: PendingIdeaStore(defaults: nil),
            moderation: moderation
        )
        if following {
            // Found 12 and 10 days ago, and read: "Earlier".
            store.follow("widgets", isOwn: true, seen: .open)
            store.takeIn(.init(listed: [Self.idea("widgets", .closed)]), isVisible: { _ in true })
            clock = Self.now.addingTimeInterval(-10 * 24 * 3600)
            store.follow("csv", isOwn: false, seen: .open)
            store.takeIn(.init(listed: [Self.idea("csv", .planned)]), isVisible: { _ in true })
            store.markRead(Set(store.notifications.map(\.id)))
            // Yesterday and two hours ago, unread: "New".
            store.follow("photos", isOwn: true, seen: .open)
            store.follow("biweekly", isOwn: false, seen: .planned)
            store.follow("icons", isOwn: true, seen: .inProgress)
            clock = Self.now.addingTimeInterval(-26 * 3600)
            store.takeIn(.init(listed: [Self.idea("photos", .unlikelyToBuild), Self.idea("biweekly", .inProgress)]), isVisible: { _ in true })
            clock = Self.now.addingTimeInterval(-2 * 3600)
        }
        let board = FeedbackListVM(
            client: FeedzzieAPIClient(
                baseURL: URL(string: "https://feedzzie.test")!,
                apiKey: "fz_pub_test",
                bundleId: nil,
                configuration: state.makeConfiguration(),
                maxRetries: 0
            ),
            anonymousID: "anon-1",
            moderation: moderation,
            ideaUpdates: reader
        )
        let loaded = expectation(description: "the board loaded")
        Task {
            await board.loadUnlessRecent()
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 10)
        return board
    }

    /// A row of the sample's ideas with `status`, titled as the page titles it.
    private static func idea(_ id: String, _ status: IdeaStatus) -> Idea {
        let language = Bundle.module.preferredLocalizations.first ?? "en"
        let title = samples[language]?.first { $0.0 == id }?.1 ?? id
        return Idea(id: id, title: title, status: status, voteCount: 1, commentCount: 0, createdAt: now)
    }

    private static func page(_ ideas: [(String, String, String, Int)]) -> String {
        let rows = ideas.map { id, title, status, votes in
            #"""
            { "id": "\#(id)", "title": "\#(title)", "description": null, "status": "\#(status)",
              "vote_count": \#(votes), "comment_count": 0, "created_at": "2026-11-10T10:00:00.000Z", "topic": null }
            """#
        }
        return #"""
        { "ideas": [\#(rows.joined(separator: ","))], "total": \#(rows.count), "hasMore": false,
          "pagination": { "page": 1, "per_page": 20, "total": \#(rows.count), "total_pages": 1, "has_more": false } }
        """#
    }

    @MainActor
    private func render<V: View>(_ view: V, dark: Bool, to url: URL) throws {
        let size = NSSize(width: 420, height: 900)
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let content = view
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(origin: .zero, size: size)
        host.appearance = appearance
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        host.layoutSubtreeIfNeeded()

        let scale = 2
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: url)
        window.contentView = nil
    }
}
#endif
