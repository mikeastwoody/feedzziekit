import SwiftUI

/// A small capsule badge that renders an ``IdeaStatus`` with a label + color.
///
/// Used by ``Feedzzie.FeedbackListView`` rows and the idea detail when
/// ``FeedzzieConfig/statusBadge`` is `.show`. Each status has its own ink on
/// its own fill (``FZPalette``), readable at 4.5:1 in light and in dark
/// whatever the host's accent.
public struct StatusBadge: View {
    private let status: IdeaStatus

    public init(_ status: IdeaStatus) {
        self.status = status
    }

    public var body: some View {
        let colors = FZPalette.label(for: status)
        Text(label)
            .font(Self.font)
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.vertical, 3)
            .background(colors.fill, in: badgeShape)
            .foregroundStyle(colors.ink)
            .accessibilityLabel(label)
            .accessibilityIdentifier("feedzzie.statusBadge.\(status.rawValue)")
    }

    private static let font = Font.footnote.weight(.semibold)
    private static let horizontalPadding: CGFloat = 10

    /// The badge's label in its font, with its margins, for measuring its
    /// widest word (``View/feedzzieWholeWords(_:)``).
    static func wordsRun(for status: IdeaStatus) -> FZWordsRun {
        FZWordsRun(text: label(for: status), font: font, padding: horizontalPadding)
    }

    /// The pill background. Derives its roundness from ``FeedzzieTheme/cornerRadius``;
    /// at the default radius a short badge clamps to a capsule, so the original
    /// pill look is preserved while a custom theme can square it off or round it more.
    private var badgeShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Feedzzie.theme.cornerRadius, style: .continuous)
    }

    /// Human-readable, localized label for the status. `pending_review` (a new
    /// idea waiting for moderation) has its own catalog key; other unknown
    /// statuses fall back to a title-cased version of the raw snake_case.
    private var label: String {
        Self.label(for: status)
    }

    /// The accent color for a status, which tints the roadmap's column
    /// headers.
    static func color(for status: IdeaStatus) -> Color {
        switch status {
        case .open: return .blue
        case .underConsideration: return .purple
        case .planned: return .indigo
        case .inProgress: return .orange
        case .shipped: return .green
        case .closed: return .secondary
        case .unlikelyToBuild: return .red
        case .unknown: return .secondary
        }
    }

    /// The localized label for a status. Shared so the roadmap board can title
    /// its columns with the same copy as the inline badge.
    static func label(for status: IdeaStatus) -> String {
        switch status {
        case .open: return FZStrings.string("feedzzie.status.open")
        case .underConsideration: return FZStrings.string("feedzzie.status.underConsideration")
        case .planned: return FZStrings.string("feedzzie.status.planned")
        case .inProgress: return FZStrings.string("feedzzie.status.inProgress")
        case .shipped: return FZStrings.string("feedzzie.status.shipped")
        case .closed: return FZStrings.string("feedzzie.status.closed")
        case .unlikelyToBuild: return FZStrings.string("feedzzie.status.unlikelyToBuild")
        case .unknown("pending_review"): return FZStrings.string("feedzzie.status.pendingReview")
        case .unknown(let raw):
            return raw
                .split(separator: "_")
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")
        }
    }
}

#Preview("Statuses") {
    VStack(alignment: .leading, spacing: 8) {
        StatusBadge(.open)
        StatusBadge(.underConsideration)
        StatusBadge(.planned)
        StatusBadge(.inProgress)
        StatusBadge(.shipped)
        StatusBadge(.closed)
        StatusBadge(.unlikelyToBuild)
        StatusBadge(.unknown("pending_review"))
        StatusBadge(.unknown("needs_more_info"))
    }
    .padding()
}
