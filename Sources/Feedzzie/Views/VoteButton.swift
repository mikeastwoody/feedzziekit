import SwiftUI

/// A compact upvote pill: an upward chevron above the vote count. Before the
/// user votes it is a quiet fill (``FZPalette/quietFill``) in the primary ink;
/// once they vote it is filled with the active ``FeedzzieTheme/primaryColor``,
/// with its lightness lowered until white reaches 4.5:1 on it, 7:1 with
/// Increase Contrast, in light and in dark, and carries white.
///
/// The button is purely presentational — it reports taps via `onToggle`. The
/// optimistic flip and rollback live in ``FeedbackListVM/toggleVote(_:)``; this
/// view just renders the current `isVoted` / `count` state it is handed, so it
/// updates instantly when the view model mutates them.
///
/// The whole pill is a single 52×60 pt tap target with a VoiceOver
/// label/value ("Vote · N votes" / "Remove vote · N votes"), selected
/// (`.isSelected`) once the user voted.
///
/// > Note: Targets the iOS 16 / macOS 13 floor — `contentTransition(.numericText())`
/// > and the `spring` animation curve are both available there.
@available(iOS 16, macOS 13, *)
public struct VoteButton: View {
    private let count: Int
    private let isVoted: Bool
    private let tint: Color
    private let onToggle: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        count: Int,
        isVoted: Bool,
        tint: Color,
        onToggle: @escaping () -> Void
    ) {
        self.count = count
        self.isVoted = isVoted
        self.tint = tint
        self.onToggle = onToggle
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Feedzzie.theme.cornerRadius, style: .continuous)
    }

    /// The voted pill's fill, lowered until white reads on it; the quiet fill
    /// before the user votes.
    private var fill: Color {
        isVoted ? FZFilledInk.fill(tint, scheme: colorScheme, contrast: colorSchemeContrast) : FZPalette.quietFill
    }

    private var foreground: Color {
        isVoted ? FZFilledInk.ink : .primary
    }

    public var body: some View {
        Button(action: onToggle) {
            VStack(spacing: 2) {
                Image(systemName: Feedzzie.theme.voteIcon)
                    .font(.footnote.weight(.bold))
                Text(count, format: .number)
                    .font(.body.weight(.bold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .frame(minWidth: 52, minHeight: 60)
            .foregroundStyle(foreground)
            .background(fill, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: isVoted)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: count)
        .accessibilityIdentifier("feedzzie.voteButton")
        .accessibilityLabel(isVoted
            ? FZStrings.string("feedzzie.vote.removeVote")
            : FZStrings.string("feedzzie.vote.vote"))
        .accessibilityValue(FZStrings.format("feedzzie.vote.count", count))
        .accessibilityAddTraits(isVoted ? [.isButton, .isSelected] : .isButton)
    }
}

/// The idea detail's vote: a wide button that says what it does and how many
/// voted ("Vote · 43 votes", "Voted · 43 votes"), on the quiet fill before the
/// user votes and filled with the accent, lowered under white, once they do.
/// Voted, and when a vote can be removed (``FeedzzieConfig/allowUndoVote``),
/// a line under it says that tapping again removes it.
@available(iOS 16, macOS 13, *)
struct FZLargeVoteButton: View {
    let count: Int
    let isVoted: Bool
    let tint: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: max(Feedzzie.theme.cornerRadius, 12), style: .continuous)
    }

    private var fill: Color {
        isVoted ? FZFilledInk.fill(tint, scheme: colorScheme, contrast: colorSchemeContrast) : FZPalette.quietFill
    }

    /// "Voted · 43 votes" or "Vote · 43 votes".
    var title: String {
        let state = isVoted ? FZStrings.string("feedzzie.vote.voted") : FZStrings.string("feedzzie.vote.vote")
        return "\(state) · \(FZStrings.format("feedzzie.vote.count", count))"
    }

    /// Whether the line about removing the vote shows.
    var showsUndoHint: Bool {
        isVoted && Feedzzie.config.allowUndoVote
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: Feedzzie.theme.voteIcon)
                        .font(.body.weight(.bold))
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(isVoted ? FZFilledInk.ink : Color.primary)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(fill, in: shape)
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: isVoted)
            .accessibilityLabel(isVoted
                ? FZStrings.string("feedzzie.vote.removeVote")
                : FZStrings.string("feedzzie.vote.vote"))
            .accessibilityValue(FZStrings.format("feedzzie.vote.count", count))
            .accessibilityAddTraits(isVoted ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("feedzzie.detail.vote")

            if showsUndoHint {
                Text(FZStrings.string("feedzzie.vote.undoHint"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The detail's vote, read from the board that votes on the idea: the board
/// that opened the detail, or one of the idea alone.
@available(iOS 16, macOS 13, *)
struct FZDetailVoteButton: View {
    @ObservedObject var board: FeedbackListVM
    let detail: IdeaDetailVM
    let tint: Color

    private var idea: Idea { detail.idea }

    var body: some View {
        FZLargeVoteButton(count: board.voteCount(of: idea), isVoted: board.hasVoted(idea), tint: tint) {
            Task { await detail.toggleVote(on: board) }
        }
    }
}

/// What stands in a row's vote on a board whose `/config` turned votes off
/// (``BoardAnonymousAccess/allowsVotes``): the vote's symbol and number, as the
/// roadmap's cards show them, in the vote's slot. It is laid out as
/// ``VoteButton`` is, so the text column beside it does not move when `/config`
/// answers. It has no fill, so nothing about it looks tappable, and a tap on it
/// is a tap on the row. In the primary ink, it reads on every theme, with
/// Increase Contrast too. VoiceOver reads the count ("43 votes") as text.
@available(iOS 16, macOS 13, *)
struct FZReadOnlyVoteCount: View {
    let count: Int

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: Feedzzie.theme.voteIcon)
                .font(.footnote.weight(.bold))
            Text(count, format: .number)
                .font(.body.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frame(minWidth: 52, minHeight: 60)
        .foregroundStyle(Color.primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FZStrings.format("feedzzie.vote.count", count))
        .accessibilityRemoveTraits(.isButton)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("feedzzie.voteCount")
    }
}

/// What stands in the detail's vote on a board whose `/config` turned votes off
/// (``BoardAnonymousAccess/allowsVotes``): a plain line with the vote's symbol
/// and how many voted ("43 votes"), read from the board that shows the idea.
/// VoiceOver reads it as text.
@available(iOS 16, macOS 13, *)
struct FZDetailVoteCount: View {
    @ObservedObject var board: FeedbackListVM
    let idea: Idea

    private var title: String {
        FZStrings.format("feedzzie.vote.count", board.voteCount(of: idea))
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: Feedzzie.theme.voteIcon)
                .font(.body.weight(.bold))
            Text(title)
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Color.primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityRemoveTraits(.isButton)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("feedzzie.detail.voteCount")
    }
}

@available(iOS 16, macOS 13, *)
#Preview("Vote states") {
    VStack(spacing: 24) {
        HStack(spacing: 24) {
            VoteButton(count: 12, isVoted: false, tint: .indigo) {}
            VoteButton(count: 13, isVoted: true, tint: .indigo) {}
            FZReadOnlyVoteCount(count: 12)
        }
        FZLargeVoteButton(count: 42, isVoted: false, tint: .indigo) {}
        FZLargeVoteButton(count: 43, isVoted: true, tint: .indigo) {}
    }
    .padding()
}
