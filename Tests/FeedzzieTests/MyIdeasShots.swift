#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import Feedzzie

/// Renders "My ideas" on macOS, with no simulator, to PNGs in the directory
/// `FZ_SHOTS_DIR` names (pass it to `xcodebuild test` as
/// `TEST_RUNNER_FZ_SHOTS_DIR`, and the language with `-testLanguage`): a card
/// with an idea the team merged into another, one not published and one
/// published, in light, in dark and in light at an accessibility text size.
/// Without it the test renders nothing and passes: it is a tool for reviewing
/// the screen, not a check.
///
/// The record is filled as a load leaves it, within the wait after it, so the
/// screen sends nothing. It is drawn in an off-screen window with
/// `cacheDisplay(in:to:)`, as `IdeaUpdatesShots` draws "Notifications".
final class MyIdeasShots: XCTestCase {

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

    private struct Sample {
        let merged: String
        let main: String
        let rejected: String
        let published: String
    }

    private static let samples: [String: Sample] = [
        "en": Sample(merged: "Night theme for the app", main: "Dark mode",
                     rejected: "Sync with my smartwatch", published: "Export statistics to CSV"),
        "es": Sample(merged: "Tema nocturno para la app", main: "Modo oscuro",
                     rejected: "Sincronizar con mi reloj", published: "Exportar las estadísticas en CSV"),
        "de": Sample(merged: "Nachtmodus für die App", main: "Dunkler Modus",
                     rejected: "Mit meiner Smartwatch synchronisieren", published: "Statistiken als CSV exportieren"),
    ]

    @MainActor
    func testRenderMyIdeasWithAMergedIdeaWhenAsked() throws {
        guard let directory = ProcessInfo.processInfo.environment["FZ_SHOTS_DIR"], !directory.isEmpty else { return }
        let language = Bundle.module.preferredLocalizations.first ?? "en"
        let sample = try XCTUnwrap(Self.samples[language], "no sample ideas for \(language)")
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        state.respond { _ in .failure(.notConnectedToInternet) }

        _ = NSApplication.shared
        let variants: [(name: String, dark: Bool, size: DynamicTypeSize)] = [
            ("light", false, .large),
            ("dark", true, .large),
            ("ax3-light", false, .accessibility3),
        ]
        for variant in variants {
            let store = makeStore(sample)
            let screen = NavigationStack {
                FZMyIdeasView(viewModel: MyIdeasVM(client: self.makeClient(), store: store))
            }
            .dynamicTypeSize(variant.size)
            try render(screen, dark: variant.dark,
                       to: URL(fileURLWithPath: "\(directory)/\(language)-my-ideas-merged-\(variant.name).png"))
        }
    }

    /// A record as a load leaves it: the merged idea newest, then the one not
    /// published, then the published one; within the wait, so nothing is
    /// sent.
    @MainActor
    private func makeStore(_ sample: Sample) -> SentIdeaStore {
        var clock = Date(timeIntervalSince1970: 1_795_700_000)
        let store = SentIdeaStore(defaults: nil, now: { clock })
        store.record(row("published-1", sample.published), pending: true)
        clock = clock.addingTimeInterval(3600)
        store.record(row("rejected-1", sample.rejected), pending: true)
        clock = clock.addingTimeInterval(3600)
        store.record(row("merged-1", sample.merged), pending: true)
        store.update(published: [Idea(id: "published-1", title: sample.published, status: .planned, voteCount: 58,
                                      commentCount: 4, createdAt: clock)])
        store.update(reviews: [
            "rejected-1": FZIdeaReview(status: .gone),
            "merged-1": FZIdeaReview(status: .gone, mergedInto: "main-1"),
        ])
        store.update(mainIdeas: [row("main-1", sample.main)], asked: ["main-1"])
        store.refreshCooldown.recordSuccess(waiting: .seconds(3600))
        return store
    }

    private func row(_ id: String, _ title: String) -> Idea {
        Idea(id: id, title: title, status: .open, voteCount: 12, commentCount: 0,
             createdAt: Date(timeIntervalSince1970: 1_795_700_000))
    }

    private func makeClient() -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            bundleId: nil,
            session: URLSession(configuration: state.makeConfiguration()),
            maxRetries: 0,
            pause: { _ in }
        )
    }

    @MainActor
    private func render<V: View>(_ view: V, dark: Bool, to url: URL) throws {
        let size = NSSize(width: 390, height: 900)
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
