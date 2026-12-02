import SwiftUI

/// A single comment row: author + optional "Team" badge, the body, a relative
/// timestamp, and a Reply affordance. Replies are indented one level.
///
/// Purely presentational — it reports a reply tap via `onReply`. Threading and
/// posting live in ``IdeaDetailVM``.
@available(iOS 16, macOS 13, *)
struct CommentRow: View {
    let comment: Comment
    let isReply: Bool
    let tint: Color
    let onReply: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var authorName: String {
        let trimmed = comment.authorName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty { return trimmed }
        return FZStrings.string("feedzzie.comments.anonymous")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Author + timestamp + body read as one VoiceOver element…
            VStack(alignment: .leading, spacing: 6) {
                header
                Text(comment.content)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            // …but the Reply button stays a separate, actionable element.
            replyButton
        }
        .padding(.leading, isReply ? 24 : 0)
        .padding(.vertical, Feedzzie.theme.spacing(4))
        .accessibilityIdentifier(isReply ? "feedzzie.comment.reply" : "feedzzie.comment")
    }

    // At the accessibility text sizes the timestamp moves below the author, so
    // the name, the "Team" badge and the time are not squeezed onto one line.
    @ViewBuilder
    private var header: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                author
                timestamp
            }
        } else {
            HStack(spacing: 8) {
                author
                Spacer(minLength: 0)
                timestamp
            }
        }
    }

    private var author: some View {
        HStack(spacing: 8) {
            Text(authorName)
                .font(.subheadline.weight(.semibold))
            if comment.isAdmin {
                adminBadge
            }
        }
    }

    private var timestamp: some View {
        Text(comment.createdAt, style: .relative)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    private var adminBadge: some View {
        Text(FZStrings.string("feedzzie.comments.admin"))
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: Feedzzie.theme.cornerRadius, style: .continuous))
            .foregroundStyle(tint)
            .accessibilityIdentifier("feedzzie.comment.adminBadge")
    }

    @ViewBuilder
    private var replyButton: some View {
        // Only top-level comments can be replied to (single level of threading).
        if !isReply {
            Button(action: onReply) {
                Text(FZStrings.string("feedzzie.comments.reply"))
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(tint)
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityLabel(FZStrings.string("feedzzie.comments.reply"))
            .accessibilityIdentifier("feedzzie.comment.replyButton")
        }
    }
}

@available(iOS 16, macOS 13, *)
#Preview("Comments") {
    List {
        CommentRow(
            comment: Comment(id: "1", content: "Please add dark mode!", authorName: "Ada", isAdmin: false, createdAt: .now),
            isReply: false,
            tint: .indigo
        ) {}
        CommentRow(
            comment: Comment(id: "2", content: "Great idea — it's on our roadmap.", authorName: "Feedzzie Team", isAdmin: true, parentId: "1", createdAt: .now),
            isReply: true,
            tint: .indigo
        ) {}
    }
    .listStyle(.plain)
}
