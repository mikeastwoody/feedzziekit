import SwiftUI
import XCTest
@_spi(Testing) @testable import Feedzzie

/// FeedzzieKit 0.1.1: the board takes the host app's own title and the idea
/// detail does not count comments it hides. FeedzzieKit 0.2.0: the votes move
/// to the detail's vote button, and the SDK's sheets say "Submit", "Cancel"
/// and "Done" in words on every iOS version, instead of the iOS 26 ✓ and ✕.
final class SheetAndBoardChromeTests: XCTestCase {

    override func tearDown() {
        MainActor.assumeIsolated { Feedzzie.config = FeedzzieConfig() }
        super.tearDown()
    }

    // MARK: - Board title

    @MainActor
    func testBoardTitleDefaultsToTheSDKTitle() {
        let config = FeedzzieConfig()
        XCTAssertNil(config.boardTitle)
        XCTAssertEqual(config.resolvedBoardTitle, FZStrings.string("feedzzie.list.title"))
    }

    @MainActor
    func testBoardTitleReplacesTheSDKTitle() {
        var config = FeedzzieConfig()
        config.boardTitle = "Sugerencias y roadmap"
        XCTAssertEqual(config.resolvedBoardTitle, "Sugerencias y roadmap")
        XCTAssertEqual(FeedzzieConfig(boardTitle: "Ideas").resolvedBoardTitle, "Ideas")
    }

    @MainActor
    func testBlankBoardTitleKeepsTheSDKTitle() {
        for blank in ["", "   ", "\n\t"] {
            let config = FeedzzieConfig(boardTitle: blank)
            XCTAssertEqual(config.resolvedBoardTitle, FZStrings.string("feedzzie.list.title"), "\"\(blank)\"")
        }
    }

    /// The board titles itself with the title the host set, read live.
    @MainActor
    func testFeedbackListViewTitlesItselfWithTheBoardTitle() {
        let board = Feedzzie.FeedbackListView()
        XCTAssertEqual(board.boardTitle, FZStrings.string("feedzzie.list.title"))
        Feedzzie.config.boardTitle = "Sugerencias y roadmap"
        XCTAssertEqual(board.boardTitle, "Sugerencias y roadmap")
    }

    // MARK: - Comment count on the detail

    private func idea(commentCount: Int) -> Idea {
        Idea(
            id: "idea-1",
            title: "Export the statistics",
            description: "As a spreadsheet.",
            status: .underConsideration,
            voteCount: 12,
            commentCount: commentCount,
            createdAt: .now
        )
    }

    /// With the comments hidden, the detail neither shows "0 comments" nor its
    /// icon.
    @MainActor
    func testDetailMetadataHidesTheCommentCountWhenCommentsAreHidden() {
        Feedzzie.config.commentSection = .hide
        let row = IdeaMetadataRow(idea: idea(commentCount: 0)).body

        let texts = reflectedValues(of: Text.self, in: row)
        XCTAssertFalse(texts.contains(Text(verbatim: FZStrings.format("feedzzie.detail.commentCount", 0))))
        XCTAssertFalse(reflectedValues(of: Image.self, in: row).contains(Image(systemName: "bubble.left")))
    }

    /// The detail's vote says what it does and how many voted, before and
    /// after the user votes; "tap again" shows only while a vote can be
    /// removed.
    @MainActor
    func testTheDetailsVoteSaysItsStateAndCount() {
        let count = FZStrings.format("feedzzie.vote.count", 12)
        let vote = FZLargeVoteButton(count: 12, isVoted: false, tint: .indigo) {}
        XCTAssertEqual(vote.title, "\(FZStrings.string("feedzzie.vote.vote")) · \(count)")
        XCTAssertFalse(vote.showsUndoHint)

        let voted = FZLargeVoteButton(count: 12, isVoted: true, tint: .indigo) {}
        XCTAssertEqual(voted.title, "\(FZStrings.string("feedzzie.vote.voted")) · \(count)")
        XCTAssertTrue(voted.showsUndoHint)
        Feedzzie.config.allowUndoVote = false
        XCTAssertFalse(voted.showsUndoHint)
    }

    @MainActor
    func testDetailMetadataShowsTheCommentCountWithComments() {
        Feedzzie.config.commentSection = .show
        let row = IdeaMetadataRow(idea: idea(commentCount: 3)).body

        let texts = reflectedValues(of: Text.self, in: row)
        XCTAssertTrue(texts.contains(Text(verbatim: FZStrings.format("feedzzie.detail.commentCount", 3))))
        XCTAssertTrue(reflectedValues(of: Image.self, in: row).contains(Image(systemName: "bubble.left")))
    }

    // MARK: - Sheet bar buttons

    /// Before iOS 26 the button shows its title as text. Cancel and close
    /// discard, in the primary ink; confirm carries no role and keeps the
    /// accent.
    @MainActor
    func testToolbarRoleButtonBeforeIOS26ShowsItsTitleAsText() {
        let cases: [(role: FZToolbarRoleButton.Role, textRoles: [ButtonRole])] = [
            (.confirm, []),
            (.cancel, [.cancel]),
            (.close, [.cancel]),
        ]
        for (role, textRoles) in cases {
            let body = FZToolbarRoleButton(role, title: "Submit", isModernOS: false) {}.body

            XCTAssertEqual(reflectedValues(of: Button<Text>.self, in: body).count, 1, "\(role)")
            XCTAssertEqual(reflectedValues(of: Text.self, in: body), [Text(verbatim: "Submit")], "\(role)")
            XCTAssertEqual(reflectedValues(of: ButtonRole.self, in: body), textRoles, "\(role)")
            XCTAssertEqual(reflectedValues(of: Color.self, in: body).contains(.primary), role != .confirm, "\(role)")
        }
    }

    /// From iOS 26 too, the buttons show their titles as text, never the
    /// system ✓ or ✕ glyph. Cancel and close keep the cancel role; a confirm
    /// with no fill is the bar's own text button.
    @MainActor
    func testToolbarRoleButtonFromIOS26StillShowsItsTitleAsText() throws {
        #if compiler(>=6.2)
        guard #available(iOS 26, macOS 26, *) else {
            throw XCTSkip("The Liquid Glass bar buttons need iOS 26 / macOS 26.")
        }
        let cases: [(role: FZToolbarRoleButton.Role, textRoles: [ButtonRole])] = [
            (.confirm, []),
            (.cancel, [.cancel]),
            (.close, [.cancel]),
        ]
        for (role, textRoles) in cases {
            let body = FZToolbarRoleButton(role, title: "Submit", isModernOS: true) {}.body

            XCTAssertEqual(reflectedValues(of: Button<Text>.self, in: body).count, 1, "\(role)")
            XCTAssertTrue(reflectedValues(of: Button<DefaultButtonLabel>.self, in: body).isEmpty, "\(role)")
            XCTAssertTrue(reflectedValues(of: Image.self, in: body).isEmpty, "\(role)")
            XCTAssertEqual(reflectedValues(of: Text.self, in: body), [Text(verbatim: "Submit")], "\(role)")
            XCTAssertEqual(reflectedValues(of: ButtonRole.self, in: body), textRoles, "\(role)")
        }
        #else
        throw XCTSkip("Built without the iOS 26 SDK: only the text branch exists.")
        #endif
    }

    /// The kit reads no environment variable: the demo app forces the
    /// pre-iOS 26 design through the `Testing` SPI, and every adaptive
    /// control then takes that branch by default.
    @MainActor
    func testForcingTheLegacyDesignTakesThePreIOS26BranchByDefault() throws {
        #if compiler(>=6.2)
        guard #available(iOS 26, macOS 26, *) else {
            throw XCTSkip("The Liquid Glass branch needs iOS 26 / macOS 26.")
        }
        XCTAssertTrue(FZAdaptive.isModernOS)
        Feedzzie.forcesLegacyDesign = true
        defer { Feedzzie.forcesLegacyDesign = false }

        XCTAssertFalse(FZAdaptive.isModernOS)
        XCTAssertFalse(FZToolbarRoleButton(.confirm, title: "Submit", fill: .indigo) {}.isModernOS)
        XCTAssertFalse(FZNewIdeaButton(title: "Suggest an idea", tint: .indigo) {}.isModernOS)
        #else
        throw XCTSkip("Built without the iOS 26 SDK: only the pre-iOS 26 branch exists.")
        #endif
    }
}
