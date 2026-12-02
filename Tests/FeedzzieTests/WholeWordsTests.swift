import SwiftUI
import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.2.3: no word is split across two lines. At the largest text
/// sizes the board cut "estadísticas" into "estadís-ticas" beside the vote; a
/// row now puts the vote above words that do not fit beside it, and a word
/// wider than its whole line lowers the text size until it fits.
final class WholeWordsTests: XCTestCase {

    func testEachWordIsALineOfItsOwnAndAHyphenEndsOne() {
        XCTAssertEqual(FZWords.lines("Exportar las  estadísticas\nen CSV"), "Exportar\nlas\nestadísticas\nen\nCSV")
        XCTAssertEqual(FZWords.lines("Lock Screen-Widget / iOS"), "Lock\nScreen-\nWidget /\niOS")
        XCTAssertEqual(FZWords.lines("Sugerencias\u{00A0}y roadmap"), "Sugerencias\u{00A0}y\nroadmap")
        XCTAssertEqual(FZWords.lines(""), "")
    }

    /// Text written without spaces breaks its lines between its characters:
    /// its words are a character or two, not the whole sentence.
    func testTextWithoutSpacesHasAWordForEachCharacterOrSo() {
        for text in [japanese, "希望能用电子表格查看记录"] {
            let words = FZWords.lines(text).split(separator: "\n")
            XCTAssertGreaterThan(words.count, text.count / 2, text)
            XCTAssertLessThanOrEqual(words.map(\.count).max() ?? 0, 2, text)
        }
    }

    /// A row whose description is a Japanese sentence keeps the vote beside
    /// it at the default size: the sentence wraps beside the vote, as any
    /// sentence does, instead of moving the vote above it.
    @MainActor
    func testTextWithoutSpacesKeepsTheVoteBesideItAtTheDefaultSize() throws {
        let row = FZVoteRowLayout {
            Color.clear.frame(width: 63, height: 60)
            Text(japanese)
                .font(.subheadline)
                .feedzzieWholeWords([FZWordsRun(text: japanese, font: .subheadline)])
        }
        let sentence = CGFloat(try XCTUnwrap(renderedWidth(of: Text(japanese).font(.subheadline), size: .large)))
        XCTAssertGreaterThan(sentence, 330 - 63 - 12, "the sentence does not fit on one line beside the vote")
        XCTAssertEqual(try XCTUnwrap(renderedHeight(of: row, width: 330, size: .large)), 60, "the vote beside the texts")
    }

    /// Where a long word lowers the text below the accessibility sizes, the
    /// text still wraps in full, as at the user's size, instead of ending in
    /// an ellipsis after two lines.
    @MainActor
    func testALoweredSizeKeepsTheLineLimitsOfTheUsersSize() throws {
        let longWord = "Benachrichtigungseinstellungen"
        func description(_ words: Int) -> some View {
            let text = ([longWord] + Array(repeating: "statistics", count: words)).joined(separator: " ")
            return Text(text)
                .font(.subheadline)
                .feedzzieLineLimit(2)
                .feedzzieWholeWords([FZWordsRun(text: text, font: .subheadline)])
        }
        let atUsersSize = CGFloat(try XCTUnwrap(renderedWidth(of: Text(longWord).font(.subheadline), size: .accessibility1)))
        let atDefaultSize = CGFloat(try XCTUnwrap(renderedWidth(of: Text(longWord).font(.subheadline), size: .large)))
        try XCTSkipUnless(atUsersSize > atDefaultSize + 1, "fonts do not follow Dynamic Type here (macOS)")
        // The long word fits at the default size, not at the accessibility ones.
        let width = atDefaultSize + 1
        let short = try XCTUnwrap(renderedHeight(of: description(8), width: width, size: .accessibility3))
        let long = try XCTUnwrap(renderedHeight(of: description(24), width: width, size: .accessibility3))
        XCTAssertGreaterThan(long, short + 40, "wraps in full")
    }

    /// A word wider than its line at every size, the default one included,
    /// keeps the user's size: a smaller size would not keep it whole either.
    @MainActor
    func testAWordWiderThanItsLineAtEverySizeKeepsTheUsersSize() throws {
        let title = "Benachrichtigungseinstellungen pro Gewohnheit"
        let wordAtDefaultSize = try XCTUnwrap(renderedWidth(of: Text("Benachrichtigungseinstellungen").font(.title.bold()), size: .large))
        XCTAssertGreaterThan(wordAtDefaultSize, 120, "the word does not fit 120 pt at the default size")

        let drawn = DrawnTextSize().feedzzieWholeWords([FZWordsRun(text: title, font: .title.bold())])
        let height = try XCTUnwrap(renderedHeight(of: drawn, width: 120, size: .accessibility5))
        XCTAssertEqual(height, DrawnTextSize.height(at: .accessibility5), "drawn at AX5")
    }

    /// Each text of a row takes its own size. At AX5, in a row 240 pt wide, a
    /// title whose word fits at no size keeps AX5, and the description beside
    /// it still lowers its own size until "Benachrichtigungen" fits whole,
    /// instead of staying at AX5 with the title and splitting that word.
    @MainActor
    func testEachTextOfARowTakesItsOwnSize() throws {
        let title = "Benachrichtigungseinstellungen pro Gewohnheit"
        let description = "Ich möchte die Benachrichtigungen für jede Gewohnheit einzeln einstellen."
        let width: CGFloat = 240
        func wordWidth(at size: DynamicTypeSize) throws -> CGFloat {
            CGFloat(try XCTUnwrap(renderedWidth(of: Text("Benachrichtigungen").font(.subheadline), size: size)))
        }
        try XCTSkipUnless(try wordWidth(at: .accessibility5) > wordWidth(at: .large), "fonts do not follow Dynamic Type here (macOS)")
        let titleWordAtDefaultSize = try XCTUnwrap(renderedWidth(of: Text("Benachrichtigungseinstellungen").font(.headline), size: .large))
        XCTAssertGreaterThan(CGFloat(titleWordAtDefaultSize), width, "the title's word fits at no size, the default one included")
        XCTAssertGreaterThan(try wordWidth(at: .accessibility5), width, "the description's word does not fit at AX5")
        let lowered = try XCTUnwrap(try FZWords.sizes(from: .accessibility5).first { try wordWidth(at: $0) <= width })

        let viewModel = FeedbackListVM()
        func row(title: String, description: String?) throws -> Int {
            let idea = Idea(id: "de", title: title, description: description, status: .open, voteCount: 3, commentCount: 0, createdAt: .now)
            return try XCTUnwrap(renderedHeight(of: IdeaRow(idea: idea, viewModel: viewModel, tint: .indigo), width: width, size: .accessibility5))
        }
        func text(_ string: String, _ font: Font, at size: DynamicTypeSize) throws -> Int {
            try XCTUnwrap(renderedHeight(of: Text(string).font(font), width: width, size: size))
        }

        // Every row puts the vote above its texts, which take the whole width.
        let full = try row(title: title, description: description)
        let withoutDescription = try row(title: title, description: nil)
        let shortTitle = try row(title: "Idee", description: description)
        XCTAssertEqual(
            full - withoutDescription, try text(description, .subheadline, at: lowered) + 4, accuracy: 2,
            "the description at \(lowered), its longest word whole"
        )
        XCTAssertEqual(
            full - shortTitle, try text(title, .headline, at: .accessibility5) - text("Idee", .headline, at: .accessibility5), accuracy: 2,
            "the title at AX5"
        )
    }

    /// The row of an idea in review keeps the words of its "In review" label
    /// whole, clock and margins included: at its narrowest beside "Yours" the
    /// label takes at most a line for each word, never a line for part of one.
    @MainActor
    func testTheRowOfAnIdeaInReviewKeepsItsLabelsWordsWhole() throws {
        let label = FZInReviewLabel()
        let labelWidth = CGFloat(try XCTUnwrap(renderedWidth(of: label, size: .large)))
        let labelOnOneLine = try XCTUnwrap(renderedHeight(of: label, width: labelWidth * 2, size: .large))
        let labelWordToALine = try XCTUnwrap(renderedHeight(of: label, width: labelWidth - 1, size: .large))

        let row = PendingIdeaRow(idea: PendingIdea(id: "new-1", title: "Tags", description: nil, submittedAt: .now))
        let narrowest = CGFloat(try XCTUnwrap(renderedWidth(of: row, size: .large))) + 1
        let wide = try XCTUnwrap(renderedHeight(of: row, width: 1000, size: .large))
        let narrow = try XCTUnwrap(renderedHeight(of: row, width: narrowest, size: .large))
        XCTAssertLessThanOrEqual(narrow - wide, labelWordToALine - labelOnOneLine + 1)
    }

    private let japanese = "スプレッドシートで記録を見られるようにしてほしいです"

    /// Lines are typeset in no language, which iOS hyphenates nowhere, only
    /// for a user whose language is one of the kit's: every other script
    /// keeps the system's typesetting.
    func testOnlyTheKitsLanguagesAreTypesetInNoLanguage() {
        XCTAssertTrue(FZWords.typesetsInNoLanguage(preferredLanguages: ["de-DE"]))
        XCTAssertTrue(FZWords.typesetsInNoLanguage(preferredLanguages: ["nb-NO", "ja-JP"]))
        XCTAssertTrue(FZWords.typesetsInNoLanguage(preferredLanguages: ["pt-BR"]))
        XCTAssertFalse(FZWords.typesetsInNoLanguage(preferredLanguages: ["ja-JP", "en"]))
        XCTAssertFalse(FZWords.typesetsInNoLanguage(preferredLanguages: []))
    }

    /// The kit's languages are its String Catalog's.
    func testTheKitsLanguagesAreTheCatalogs() {
        XCTAssertEqual(FZWords.kitLanguages, Set(Bundle.module.localizations).subtracting(["Base"]))
    }

    /// The user's size comes again last: the one shown when none fits.
    func testTheSizesTriedGoDownToTheDefaultAndNoFurther() {
        XCTAssertEqual(
            FZWords.sizes(from: .accessibility5),
            [.accessibility5, .accessibility4, .accessibility3, .accessibility2, .accessibility1, .xxxLarge, .xxLarge, .xLarge, .large, .accessibility5]
        )
        XCTAssertEqual(FZWords.sizes(from: .xLarge), [.xLarge, .large, .xLarge])
        XCTAssertEqual(FZWords.sizes(from: .large), [.large])
        XCTAssertEqual(FZWords.sizes(from: .small), [.small])
    }

    func testTheVoteGoesAboveTheTextsOnlyWhenAWordDoesNotFitBesideIt() {
        XCTAssertFalse(FZVoteRowLayout.stacks(width: 330, vote: 63, widestWord: 255, spacing: 12))
        XCTAssertTrue(FZVoteRowLayout.stacks(width: 330, vote: 63, widestWord: 256, spacing: 12))
    }

    /// A word wider than its line is drawn whole on one line, at a smaller
    /// size, where at the user's size it took two; a word that fits keeps the
    /// user's size.
    @MainActor
    func testAWordWiderThanItsLineLowersTheSizeInsteadOfSplitting() throws {
        let wordWidth = CGFloat(try XCTUnwrap(renderedWidth(of: plain(), size: .accessibility5)))
        let defaultWidth = CGFloat(try XCTUnwrap(renderedWidth(of: plain(), size: .large)))
        try XCTSkipUnless(wordWidth > defaultWidth, "fonts do not follow Dynamic Type here (macOS)")
        let oneLine = try XCTUnwrap(renderedHeight(of: plain(), width: wordWidth * 2, size: .accessibility5))

        let narrow = wordWidth * 0.8
        let split = try XCTUnwrap(renderedHeight(of: plain(), width: narrow, size: .accessibility5))
        let kept = try XCTUnwrap(renderedHeight(of: whole(), width: narrow, size: .accessibility5))
        XCTAssertGreaterThan(split, oneLine, "at the user's size the word takes two lines")
        XCTAssertLessThan(kept, oneLine, "whole, on one smaller line")

        let roomy = try XCTUnwrap(renderedHeight(of: whole(), width: wordWidth * 2, size: .accessibility5))
        XCTAssertEqual(roomy, oneLine, "with room, the user's size")
    }

    private let word = "Sperrbildschirm"

    @MainActor
    private func plain() -> some View {
        Text(word).font(.headline)
    }

    @MainActor
    private func whole() -> some View {
        Text(word).font(.headline).feedzzieWholeWords([FZWordsRun(text: word, font: .headline)])
    }
}

/// A view as many points tall as the place of the text size it is drawn at
/// among all of them: its height tells that size.
private struct DrawnTextSize: View {
    @Environment(\.dynamicTypeSize) private var size

    static func height(at size: DynamicTypeSize) -> Int {
        (DynamicTypeSize.allCases.firstIndex(of: size) ?? 0) + 1
    }

    var body: some View {
        Color.clear.frame(width: 1, height: CGFloat(Self.height(at: size)))
    }
}
