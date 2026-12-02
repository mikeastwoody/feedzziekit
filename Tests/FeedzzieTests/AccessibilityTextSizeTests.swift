import SwiftUI
import XCTest
@testable import Feedzzie

/// At the accessibility text sizes (AX1–AX5) the ideas' titles and
/// descriptions are not clamped: they wrap in full instead of ending in an
/// ellipsis ("Export the st…"). Below those sizes the board keeps its
/// two-line rows.
final class AccessibilityTextSizeTests: XCTestCase {

    func testLineLimitIsLiftedOnlyAtTheAccessibilitySizes() {
        for size in DynamicTypeSize.allCases {
            let expected: Int? = size.isAccessibilitySize ? nil : 2
            XCTAssertEqual(FZLineLimit.lineLimit(2, at: size), expected, "\(size)")
        }
        XCTAssertNil(FZLineLimit.lineLimit(2, at: .accessibility5))
        XCTAssertEqual(FZLineLimit.lineLimit(2, at: .xxxLarge), 2)
    }

    // MARK: - Screen titles

    /// A navigation bar's large title is cut at the accessibility sizes, so on
    /// iOS the screens show their title as a heading there instead. A short
    /// title keeps the large title below them, even on a 320 pt screen.
    @MainActor
    func testTitleHeadingReplacesAShortBarTitleOnlyAtTheAccessibilitySizes() {
        for size in DynamicTypeSize.allCases {
            for width in [CGFloat(320), 402] {
                let isShown = FZTitleHeading.isShown(title: "Feedback", at: size, width: width)
                #if os(iOS)
                XCTAssertEqual(isShown, size.isAccessibilitySize, "\(size) at \(width) pt")
                #else
                XCTAssertFalse(isShown, "\(size) at \(width) pt")
                #endif
            }
        }
    }

    #if os(iOS)
    /// At AX5 the heading shows the whole title over several lines instead of
    /// cutting it ("Suggestion…").
    @MainActor
    func testTitleHeadingWrapsTheWholeTitleAtAX5() throws {
        let shown = FZTitleHeading(title: "Sugerencias y roadmap").environment(\.feedzzieShowsTitleHeading, true)
        let heading = try XCTUnwrap(renderedHeight(of: shown, width: 370, size: .accessibility5))
        let oneLine = try XCTUnwrap(renderedHeight(of: Text("Sugerencias").font(.largeTitle.bold()), width: 370, size: .accessibility5))
        XCTAssertGreaterThanOrEqual(heading, oneLine * 2 - 2, "the heading wraps the title onto a second line")
    }
    #endif

    // MARK: - Suggest an idea

    #if os(iOS)
    /// FeedzzieKit 0.2.2: "Suggest an idea" is the round "+" at the bottom
    /// trailing corner, with no title of its own on screen, so no language can
    /// break it over lines (in 0.2.1 the wide button's "Idee / + vorschla- /
    /// gen" at AX5). Like the system's bar buttons it stops growing at
    /// xxxLarge: at AX5 it is the size it is there.
    @MainActor
    func testSuggestAnIdeaStopsGrowingAtTheAccessibilitySizes() throws {
        func height(_ size: DynamicTypeSize) throws -> Int {
            try XCTUnwrap(renderedHeight(of: FZNewIdeaButton(title: "Idee vorschlagen", tint: .indigo, isModernOS: false) {}
                .fixedSize(), width: 120, size: size))
        }
        let xxxLarge = try height(.xxxLarge)
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            XCTAssertEqual(try height(size), xxxLarge, "\(size)")
        }
    }
    #endif

    // MARK: - Rendered rows

    // The same idea with a title and description of `words` words, long enough
    // at either length to need more than two lines in a 320 pt row, and short
    // enough that the AX5 rendering stays a few thousand points tall.
    private func idea(words: Int) -> Idea {
        let text = Array(repeating: "statistics", count: words).joined(separator: " ")
        return Idea(
            id: "idea-\(words)",
            title: text,
            description: text,
            status: .underConsideration,
            voteCount: 48,
            commentCount: 0,
            createdAt: .now,
            topic: Topic(name: "Statistics", color: "#6366f1")
        )
    }

    /// Clamped text renders at the same height however long it is (within a
    /// point of rounding: two clamped texts can lay out a fraction apart); text
    /// that wraps in full renders many lines taller when there is twice as much.
    @MainActor
    private func assertWrapsInFullOnlyAtAccessibilitySizes<V: View>(
        _ make: (Idea) -> V,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let short = idea(words: 16)
        let long = idea(words: 32)

        for size in [DynamicTypeSize.large, .xxxLarge] {
            let shortHeight = try XCTUnwrap(renderedHeight(of: make(short), width: 320, size: size), file: file, line: line)
            let longHeight = try XCTUnwrap(renderedHeight(of: make(long), width: 320, size: size), file: file, line: line)
            XCTAssertLessThanOrEqual(abs(longHeight - shortHeight), 2, "\(size): the row clamps its text", file: file, line: line)
        }
        for size in [DynamicTypeSize.accessibility1, .accessibility5] {
            let shortHeight = try XCTUnwrap(renderedHeight(of: make(short), width: 320, size: size), file: file, line: line)
            let longHeight = try XCTUnwrap(renderedHeight(of: make(long), width: 320, size: size), file: file, line: line)
            XCTAssertGreaterThan(longHeight, shortHeight + 40, "\(size): the row wraps its text in full", file: file, line: line)
        }
    }

    @MainActor
    func testFeedbackListRowWrapsInFullOnlyAtAccessibilitySizes() throws {
        let viewModel = FeedbackListVM()
        try assertWrapsInFullOnlyAtAccessibilitySizes { IdeaRow(idea: $0, viewModel: viewModel, tint: .indigo) }
    }

    @MainActor
    func testRoadmapCardWrapsInFullOnlyAtAccessibilitySizes() throws {
        try assertWrapsInFullOnlyAtAccessibilitySizes { RoadmapCard(idea: $0, tint: .indigo) }
    }
}
