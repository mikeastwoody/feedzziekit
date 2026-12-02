import SwiftUI

// Words are kept whole where they can be (FeedzzieKit 0.2.3). iOS hyphenates
// the text of some languages to even out its lines ("wer-den" in German), and
// at the accessibility text sizes a word wider than its line beside the vote
// was cut with a hyphen ("estadís-ticas", "exportie-ren"). Now iOS cuts no
// word to even out the lines (``View/feedzzieNoHyphenation()``), a row whose
// words do not fit beside the vote puts the vote above them and grows
// (``FZVoteRowLayout``), and each text whose word does not fit even its whole
// line takes, on its own, the largest text size at which it fits, down to the
// default one, or keeps the user's when it fits at none, where that word still
// breaks (``View/feedzzieWholeWords(_:)``).

/// A text a view draws, in the font it draws it in, for measuring its widest
/// word (``View/feedzzieWholeWords(_:)``).
struct FZWordsRun {
    let text: String
    let font: Font
    /// Room the view leaves on each side of the text (a badge's padding).
    var padding: CGFloat = 0
    /// The symbol the view draws before the text, in its font, `iconSpacing`
    /// from it.
    var systemImage: String? = nil
    var iconSpacing: CGFloat = 0
}

/// The words of a text, for measuring the widest one.
enum FZWords {
    /// `text` with each word on a line of its own: a `Text` of it in a text's
    /// font is as wide as that text's widest word. A word is what lies
    /// between two places the system may break a line: it ends after a
    /// hyphen, and a text written without spaces (Chinese, Japanese, Thai)
    /// has a word for each character or so, as its lines break there.
    static func lines(_ text: String) -> String {
        let string = text as NSString
        let tokenizer = CFStringTokenizerCreate(
            nil, string as CFString, CFRange(location: 0, length: string.length), kCFStringTokenizerUnitLineBreak, nil
        )
        var lines: [String] = []
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let word = string.substring(with: NSRange(location: range.location, length: range.length))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !word.isEmpty { lines.append(word) }
        }
        return lines.joined(separator: "\n")
    }

    /// The kit's languages (its String Catalog's): all written in the Latin
    /// or Cyrillic script, which iOS hyphenates.
    static let kitLanguages: Set<String> = ["cs", "de", "en", "es", "fr", "it", "nb", "nl", "pl", "pt", "sv", "uk"]

    /// Whether lines are typeset in no particular language, so iOS cuts no
    /// word to even them out: when the user's language is one of the kit's.
    /// Any other language keeps the system's typesetting, which may adjust its
    /// line height and line breaks to its script.
    static func typesetsInNoLanguage(preferredLanguages: [String] = Locale.preferredLanguages) -> Bool {
        guard let code = preferredLanguages.first.flatMap({ Locale.Language(identifier: $0).languageCode?.identifier })
        else { return false }
        return kitLanguages.contains(code)
    }

    /// The text sizes to try, from `size` down to the default (`.large`),
    /// never below it, and `size` again last: the one shown when a word fits
    /// at none of them, as a smaller size would not keep it whole either.
    /// `size` alone when it is the default or smaller.
    static func sizes(from size: DynamicTypeSize) -> [DynamicTypeSize] {
        guard size > .large else { return [size] }
        return DynamicTypeSize.allCases.filter { $0 >= .large && $0 <= size }.reversed() + [size]
    }
}

extension View {
    /// No word in this view is cut with a hyphen to even out its lines. From
    /// iOS 17, when the user's language is one of the kit's
    /// (``FZWords/typesetsInNoLanguage(preferredLanguages:)``), its lines are
    /// typeset in no particular language (`und`), which iOS does not hyphenate
    /// to even out the lines. A word wider than its whole line is still
    /// broken, on iOS 26 with a hyphen: ``View/feedzzieWholeWords(_:)`` keeps
    /// it whole when a size down to the default one fits it.
    @ViewBuilder
    func feedzzieNoHyphenation() -> some View {
        if #available(iOS 17, macOS 14, *), FZWords.typesetsInNoLanguage() {
            self.typesettingLanguage(Locale.Language(identifier: "und"))
        } else {
            self
        }
    }

    /// This text at the largest text size, up to the user's, at which its
    /// widest word (of `runs`) fits the width it is given, so no word is split
    /// across two lines: at the user's size whenever it fits, never below the
    /// default size. Apply it to each text of a view (a title, a description,
    /// a badge with its margins), so each takes its own size and the view's
    /// other texts keep theirs.
    ///
    /// Known limitation: a word wider than its width at every size, the
    /// default one included (a very long compound, a URL), still breaks. Its
    /// text keeps the user's size, as a smaller one would not keep that word
    /// whole either, and the break stays inside that text: the view's other
    /// texts still lower their own size until their words fit.
    ///
    /// The words are measured one to a line in their fonts, never drawn nor
    /// read by VoiceOver, and the widest is the text's ideal width: a column
    /// of such texts is ideally as wide as its widest word, so a layout that
    /// puts it beside another (``FZVoteRowLayout``) knows whether its words fit
    /// there. Its line limits still follow the user's size
    /// (``View/feedzzieLineLimit(_:)``).
    func feedzzieWholeWords(_ runs: [FZWordsRun]) -> some View {
        modifier(FZWholeWords(runs: runs))
    }
}

@available(iOS 16, macOS 13, *)
private struct FZWholeWords: ViewModifier {
    let runs: [FZWordsRun]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        let lines = runs.map { FZWords.lines($0.text) }
        let sizes = FZWords.sizes(from: dynamicTypeSize)
        return ViewThatFits(in: .horizontal) {
            ForEach(sizes.indices, id: \.self) { index in
                FZProbedWidth {
                    probe(lines)
                    content
                }
                .dynamicTypeSize(sizes[index])
                .environment(\.feedzzieUserTextSize, dynamicTypeSize)
            }
        }
    }

    // Each text one word to a line (`lines`), in its font: as wide as the
    // widest word.
    private func probe(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(runs.indices, id: \.self) { index in
                HStack(spacing: runs[index].iconSpacing) {
                    if let systemImage = runs[index].systemImage {
                        Image(systemName: systemImage)
                    }
                    Text(lines[index])
                }
                .font(runs[index].font)
                .padding(.horizontal, runs[index].padding)
            }
        }
        .fixedSize()
        .hidden()
        .accessibilityHidden(true)
    }
}

/// Its second view laid out as it is; asked for its ideal width, the width of
/// its first (the probe of ``View/feedzzieWholeWords(_:)``), which is
/// placed without drawing anything.
@available(iOS 16, macOS 13, *)
private struct FZProbedWidth: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let content = subviews[1].sizeThatFits(proposal)
        guard proposal.width == nil else { return content }
        return CGSize(width: subviews[0].sizeThatFits(.unspecified).width, height: content.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        subviews[0].place(at: bounds.origin, proposal: .zero)
        subviews[1].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// A row with the vote (or what stands in its place) and the idea's texts:
/// the vote at the leading edge and the texts beside it while the texts'
/// widest word fits there (their ideal width, see
/// ``View/feedzzieWholeWords(_:)``); otherwise the vote above the texts,
/// which take the row's whole width, and the row grows.
@available(iOS 16, macOS 13, *)
struct FZVoteRowLayout: Layout {
    /// Between the vote and the texts beside it.
    var spacing: CGFloat = 12
    /// Between the vote and the texts under it.
    var stackedSpacing: CGFloat = 8

    private struct Arrangement {
        var vote: CGSize
        var textOrigin: CGPoint
        var textWidth: CGFloat?
        var size: CGSize
    }

    /// Whether the vote goes above the texts in a row `width` wide: when the
    /// texts' widest word does not fit beside it.
    static func stacks(width: CGFloat, vote: CGFloat, widestWord: CGFloat, spacing: CGFloat) -> Bool {
        vote + spacing + widestWord > width
    }

    private func arrangement(width: CGFloat?, subviews: Subviews) -> Arrangement {
        let vote = subviews[0].sizeThatFits(.unspecified)
        let texts = subviews[1]
        let widestWord = texts.sizeThatFits(.unspecified).width
        if let width, Self.stacks(width: width, vote: vote.width, widestWord: widestWord, spacing: spacing) {
            let text = texts.sizeThatFits(ProposedViewSize(width: width, height: nil))
            return Arrangement(
                vote: vote,
                textOrigin: CGPoint(x: 0, y: vote.height + stackedSpacing),
                textWidth: width,
                size: CGSize(width: width, height: vote.height + stackedSpacing + text.height)
            )
        }
        let textWidth = width.map { max(0, $0 - vote.width - spacing) }
        let text = texts.sizeThatFits(ProposedViewSize(width: textWidth, height: nil))
        return Arrangement(
            vote: vote,
            textOrigin: CGPoint(x: vote.width + spacing, y: 0),
            textWidth: textWidth,
            size: CGSize(width: width ?? vote.width + spacing + text.width, height: max(vote.height, text.height))
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        return arrangement(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let arrangement = arrangement(width: bounds.width, subviews: subviews)
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(arrangement.vote))
        subviews[1].place(
            at: CGPoint(x: bounds.minX + arrangement.textOrigin.x, y: bounds.minY + arrangement.textOrigin.y),
            proposal: ProposedViewSize(width: arrangement.textWidth, height: nil)
        )
    }
}
