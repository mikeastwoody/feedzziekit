import SwiftUI
import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.1.2: a title wider than the navigation bar's large title,
/// which takes one line and ends in an ellipsis ("Vorschläge und Road…" on a
/// 402 pt iPhone), shows as the heading that wraps instead, at every text size
/// and screen width, as it already did at the accessibility sizes. A short
/// title keeps the large title.
final class LongTitleTests: XCTestCase {

    /// Board titles the large title cut at normal text size on a 402 pt iPhone
    /// (Hazlo with FeedzzieKit 0.1.1).
    private static let longTitles = [
        "Vorschläge und Roadmap", // de
        "Sugestie i plany rozwoju", // pl
        "Пропозиції та плани розвитку", // uk
        "Suggestions et feuille de route", // fr
        "Suggestions and roadmap", // en
    ]

    /// Titles short enough for the large title on any iPhone.
    private static let shortTitles = ["Feedback", "Roadmap", "Ideas"]

    #if os(iOS)
    /// Every width from a 320 pt iPhone to a 440 pt one, and two iPad sheets.
    private static let widths = Array(stride(from: CGFloat(320), through: 440, by: 1)) + [540, 700]

    /// The system's narrowest margin on each side of the large title, so the
    /// most room the title's line can have on a screen.
    private static let barMargin: CGFloat = 16

    /// Measured the way SwiftUI lays the title out rather than the SDK's own
    /// measurement: wherever a long title stays a large title, in any font
    /// design, it fits on its line inside the bar's margins. Everywhere else
    /// the heading shows it.
    @MainActor
    func testALongTitleIsNeverALargeTitleWiderThanItsLine() throws {
        try assertNoLongTitleIsALargeTitleWiderThanItsLine(legibilityWeight: nil)
    }

    /// The same with Bold Text on, which draws the large title in a heavier,
    /// wider face.
    @MainActor
    func testWithBoldTextALongTitleIsNeverALargeTitleWiderThanItsLine() throws {
        try assertNoLongTitleIsALargeTitleWiderThanItsLine(legibilityWeight: .bold)
    }

    @MainActor
    private func assertNoLongTitleIsALargeTitleWiderThanItsLine(legibilityWeight: LegibilityWeight?) throws {
        let designs: [Font.Design] = [.default, .rounded, .serif, .monospaced]
        for title in Self.longTitles {
            for design in designs {
                for size in DynamicTypeSize.allCases {
                    let line = Text(title)
                        .font(.system(.largeTitle, design: design, weight: .bold))
                        .environment(\.legibilityWeight, legibilityWeight)
                    let titleWidth = try CGFloat(XCTUnwrap(renderedWidth(of: line, size: size)))
                    for width in Self.widths where !FZTitleHeading.isShown(
                        title: title, at: size, width: width, design: design, legibilityWeight: legibilityWeight
                    ) {
                        XCTAssertLessThanOrEqual(
                            titleWidth, width - 2 * Self.barMargin,
                            "\(title), \(design), \(size), \(String(describing: legibilityWeight)), \(width) pt: a large title would be cut"
                        )
                    }
                }
            }
        }
    }

    /// At normal text size on a 320, 375 and 402 pt iPhone the titles that were
    /// cut (de, pl, uk among them) show as the heading, and short titles keep
    /// the large title.
    @MainActor
    func testTheTitlesThatWereCutShowAsTheHeadingOnEachIPhoneWidth() {
        for width in [CGFloat(320), 375, 402] {
            for title in Self.longTitles {
                XCTAssertTrue(FZTitleHeading.isShown(title: title, at: .large, width: width), "\(title) at \(width) pt")
            }
            for title in Self.shortTitles {
                XCTAssertFalse(FZTitleHeading.isShown(title: title, at: .large, width: width), "\(title) at \(width) pt")
            }
        }
    }

    /// The heading shows a long title whole, over two lines or more, at normal
    /// text size in a 320 pt screen's list row (288 pt inside its insets).
    @MainActor
    func testTheHeadingWrapsALongTitleAtNormalTextSize() throws {
        let oneLine = try XCTUnwrap(renderedHeight(of: Text("Roadmap").font(.largeTitle.bold()), width: 288, size: .large))
        for title in Self.longTitles {
            let heading = FZTitleHeading(title: title).environment(\.feedzzieShowsTitleHeading, true)
            let height = try XCTUnwrap(renderedHeight(of: heading, width: 288, size: .large))
            XCTAssertGreaterThanOrEqual(height, oneLine * 2 - 2, "\(title) wraps onto a second line")
        }
    }

    /// Until the screen's width is measured, the bar keeps its large title below
    /// the accessibility sizes (a short title never flashes as the heading);
    /// at them the heading shows from the start.
    @MainActor
    func testAnUnmeasuredScreenDecidesByTextSizeAlone() {
        for title in Self.longTitles + Self.shortTitles {
            XCTAssertFalse(FZTitleHeading.isShown(title: title, at: .large, width: nil), title)
            XCTAssertTrue(FZTitleHeading.isShown(title: title, at: .accessibility1, width: nil), title)
        }
    }
    #else
    /// macOS has no large titles to cut: the heading never shows there.
    @MainActor
    func testNoHeadingOnMacOS() {
        for title in Self.longTitles + Self.shortTitles {
            for size in DynamicTypeSize.allCases {
                XCTAssertFalse(FZTitleHeading.isShown(title: title, at: size, width: 320), "\(title) at \(size)")
            }
        }
    }
    #endif
}
