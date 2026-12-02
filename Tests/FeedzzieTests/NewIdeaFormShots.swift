#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import Feedzzie

/// Renders the new-idea form on macOS, with no simulator, in light and dark,
/// to PNGs in the directory `FZ_SHOTS_DIR` names (pass it to `xcodebuild test`
/// as `TEST_RUNNER_FZ_SHOTS_DIR`, and the language with `-testLanguage`). Without
/// it the test renders nothing and passes: it is a tool for reviewing the form,
/// not a check.
///
/// `ImageRenderer` draws a `Form` blank on macOS (its rows are AppKit views),
/// so the form is hosted in an off-screen window and drawn with
/// `cacheDisplay(in:to:)`, in the grouped style of the iOS form.
final class NewIdeaFormShots: XCTestCase {

    override func tearDown() {
        MainActor.assumeIsolated {
            Feedzzie.config = FeedzzieConfig()
            Feedzzie.reset()
        }
        super.tearDown()
    }

    private struct Sample {
        let title: String
        let nineteen: String
        let twenty: String
    }

    private static let samples: [String: Sample] = [
        "en": Sample(title: "Dark mode", nineteen: "Easier on the eyes.", twenty: "Much easier at night"),
        "es": Sample(title: "Modo oscuro", nineteen: "Más cómoda de noche", twenty: "Mejor para la noche."),
    ]

    @MainActor
    func testRenderTheNewIdeaFormWhenAsked() throws {
        guard let directory = ProcessInfo.processInfo.environment["FZ_SHOTS_DIR"], !directory.isEmpty else { return }
        let language = Bundle.module.preferredLocalizations.first ?? "en"
        let sample = try XCTUnwrap(Self.samples[language], "no sample text for \(language)")
        XCTAssertEqual(BoardDescriptionRequirement.length(of: sample.nineteen), 19)
        XCTAssertEqual(BoardDescriptionRequirement.length(of: sample.twenty), 20)
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)

        let states: [(name: String, required: Bool, title: String, description: String)] = [
            ("off", false, sample.title, ""),
            ("on-empty", true, "", ""),
            ("on-19", true, sample.title, sample.nineteen),
            ("on-20", true, sample.title, sample.twenty),
        ]
        _ = NSApplication.shared
        for (name, required, title, description) in states {
            for dark in [false, true] {
                let vm = FeedbackListVM(client: FeedzzieAPIClient(
                    baseURL: URL(string: "https://feedzzie.test")!, apiKey: "fz_pub_test", bundleId: nil
                ), anonymousID: "anon-1")
                let form = SubmitIdeaView(
                    viewModel: vm,
                    tint: .indigo,
                    moderation: BoardModerationStore(defaults: nil),
                    board: BoardApproval(),
                    descriptionRequirement: BoardDescriptionRequirement(isRequired: required),
                    title: title,
                    description: description
                )
                let file = "\(directory)/\(language)-\(name)-\(dark ? "dark" : "light").png"
                try render(form, dark: dark, to: URL(fileURLWithPath: file))
            }
        }
    }

    @MainActor
    private func render<V: View>(_ view: V, dark: Bool, to url: URL) throws {
        let size = NSSize(width: 420, height: 900)
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // The grouped style is the iOS form's: macOS's own puts the labels
        // in a column beside the fields.
        let content = view
            .formStyle(.grouped)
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
