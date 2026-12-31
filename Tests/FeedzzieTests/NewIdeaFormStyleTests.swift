#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import Feedzzie

/// The new-idea form on macOS reads as the iOS form does: grouped, with each
/// field across the width of the form. macOS's default form style instead
/// puts the labels in a column beside narrow fields.
final class NewIdeaFormStyleTests: XCTestCase {

    override func tearDown() {
        MainActor.assumeIsolated {
            Feedzzie.config = FeedzzieConfig()
            Feedzzie.reset()
        }
        super.tearDown()
    }

    /// The "Title" field, the widest text field of the form, takes the width
    /// of its row, 329 points of 420 once grouped. In the columns style it is
    /// the 280-point column beside the label.
    @MainActor
    func testTheFormFieldsSpanTheWidthOfTheForm() throws {
        _ = NSApplication.shared
        let vm = FeedbackListVM(client: FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!, apiKey: "fz_pub_test", bundleId: nil
        ), anonymousID: "anon-1")
        let form = SubmitIdeaView(
            viewModel: vm, tint: .indigo, moderation: BoardModerationStore(defaults: nil),
            board: BoardApproval(), descriptionRequirement: BoardDescriptionRequirement(isRequired: false)
        )
        let host = NSHostingView(rootView: form.frame(width: 420, height: 700))
        host.frame = NSRect(x: 0, y: 0, width: 420, height: 700)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        host.layoutSubtreeIfNeeded()

        var widths: [CGFloat] = []
        func collect(_ view: NSView) {
            if view is NSTextField { widths.append(view.convert(view.bounds, to: host).width) }
            // A loop, not `forEach(collect)`: Swift 6.0, the declared floor,
            // takes the nested function for a throwing one there and refuses it.
            for subview in view.subviews { collect(subview) }
        }
        collect(host)
        let widest = try XCTUnwrap(widths.max(), "the form has no text field")
        XCTAssertGreaterThan(widest, 300, "the fields sit in a column beside their labels")
    }
}
#endif
