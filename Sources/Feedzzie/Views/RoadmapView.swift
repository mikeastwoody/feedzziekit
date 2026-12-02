import SwiftUI

extension Feedzzie {

    /// A public roadmap board: ideas grouped by status into columns
    /// (open → under consideration → in progress → shipped).
    ///
    /// Drop it anywhere after ``Feedzzie/configure(apiKey:environment:)``
    /// (typically inside a `NavigationStack`):
    ///
    /// ```swift
    /// NavigationStack { Feedzzie.RoadmapView() }
    /// ```
    ///
    /// There is no dedicated roadmap endpoint; the board is built by fetching
    /// `GET /api/widget/ideas` once and grouping the result by `status` (spec
    /// §3.10). On iOS the columns scroll horizontally and snap, and the board
    /// scrolls vertically when a column is taller than the screen; elsewhere
    /// they stack vertically. Tapping a card pushes ``Feedzzie/IdeaDetailView``.
    /// `closed` / `unlikely_to_build` ideas are excluded from the board (they
    /// still appear in ``Feedzzie/FeedbackListView``), and so are the ideas the
    /// user reported and those of authors they blocked on this device. A pull
    /// to refresh within ten seconds of the board's last load sends nothing
    /// and leaves the columns as they are; a load that failed does not count.
    ///
    /// > Note: Targets the iOS 16 / macOS 13 floor. On iOS 16 the horizontal
    /// > columns have a fixed width; on iOS 17+ they gain scroll snapping.
    @available(iOS 16, macOS 13, *)
    public struct RoadmapView: View {
        @StateObject private var viewModel: RoadmapVM
        @ObservedObject private var moderation = BoardModerationStore.shared
        // The idea whose detail is open: it keeps its card until the detail
        // closes, even once reported or blocked.
        @State private var openIdeaID: String?
        @Environment(\.colorScheme) private var colorScheme

        /// Creates the board. `perPage` controls how many ideas are fetched in the
        /// single (un-paginated) request — keep it large enough to cover the
        /// board (server max 100).
        public init(perPage: Int = 100) {
            _viewModel = StateObject(wrappedValue: RoadmapVM(perPage: perPage))
        }

        private var tint: Color {
            Feedzzie.theme.primaryColor.resolve(for: colorScheme)
        }

        private var title: String {
            FZStrings.string("feedzzie.roadmap.title")
        }

        /// The columns without the ideas this device keeps off the board.
        private var columns: [RoadmapVM.Column] {
            guard moderation.hasHiddenIdeas else { return viewModel.columns }
            return viewModel.columns.map {
                RoadmapVM.Column(status: $0.status, ideas: moderation.visible($0.ideas, keeping: openIdeaID))
            }
        }

        public var body: some View {
            content
                .feedzzieFontDesign(Feedzzie.theme.fontDesign)
                .feedzzieNoHyphenation()
                .feedzzieNavigationTitle(title)
                .navigationDestination(for: Idea.self) { idea in
                    Feedzzie.IdeaDetailView(idea: idea)
                        .onAppear { openIdeaID = idea.id }
                        .onDisappear { if openIdeaID == idea.id { openIdeaID = nil } }
                }
                .tint(tint)
                .task {
                    Feedzzie.emit(.roadmapOpened)
                    await viewModel.load()
                }
                // Nothing within ten seconds of the board's last load
                // (`RoadmapVM.refresh()`). In its own task, as on the
                // feedback board: a reload that outlasts the pull is not
                // cancelled with it.
                .refreshable { await Task { await viewModel.refresh() }.value }
                .alert(
                    FZStrings.string("feedzzie.error.title"),
                    isPresented: errorBinding,
                    presenting: viewModel.errorMessage
                ) { _ in
                    Button(FZStrings.string("feedzzie.action.ok"), role: .cancel) {
                        viewModel.errorMessage = nil
                    }
                } message: { Text($0) }
        }

        // MARK: - Content states

        // The title heading (where the bar's large title would be cut) and the
        // branding footer take their own place: above and below the board in
        // its scroll view, or above and below a loading / empty state, so
        // neither covers the cards. Nothing is pinned at the bottom. Loading
        // and empty share one state screen (while no column has an idea), so a
        // pull to refresh from the empty state keeps the scroll view that runs
        // it.
        @ViewBuilder
        private var content: some View {
            if columns.allSatisfy({ $0.ideas.isEmpty }) {
                FZBoardStateScreen(title: title) {
                    if viewModel.isLoading {
                        loadingState
                    } else {
                        emptyState
                    }
                }
            } else {
                board
            }
        }

        private var loadingState: some View {
            ProgressView(FZStrings.string("feedzzie.roadmap.loading"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("feedzzie.roadmap.loading")
        }

        private var emptyState: some View {
            VStack(spacing: 12) {
                Image(systemName: "map")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(FZStrings.string("feedzzie.roadmap.empty.title"))
                    .font(.headline)
                Text(FZStrings.string("feedzzie.roadmap.empty.message"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("feedzzie.roadmap.empty")
        }

        // MARK: - Board layout

        @ViewBuilder
        private var board: some View {
            #if os(iOS)
            horizontalBoard
            #else
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Feedzzie.theme.spacing(24)) {
                    ForEach(columns) { column in
                        RoadmapColumnView(column: column, tint: tint)
                    }
                }
                .padding(16)
                FeedzzieBrandingFooter()
            }
            .accessibilityIdentifier("feedzzie.roadmap.board")
            #endif
        }

        #if os(iOS)
        /// The column board: columns side by side in a horizontal scroll view,
        /// inside a vertical one. A column taller than the screen — many ideas,
        /// or the accessibility text sizes — scrolls down instead of squeezing
        /// its cards' text into an ellipsis.
        private var horizontalBoard: some View {
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    FZTitleHeading(title: title)
                        .padding(.horizontal, 16)
                    horizontalColumns
                    FeedzzieBrandingFooter()
                }
            }
        }

        /// The horizontally-scrolling columns.
        ///
        /// The columns always scroll horizontally at the iOS 16 floor (fixed
        /// ``columnWidth``). On iOS 17+ we additionally opt into view-aligned
        /// scroll snapping — `scrollTargetLayout` / `scrollTargetBehavior` /
        /// `containerRelativeFrame` are all iOS 17-only, so on iOS 16 the board
        /// simply free-scrolls without snapping. The stack is not lazy: the
        /// board has four columns, and measuring them all up front keeps the
        /// board's height from jumping as the user scrolls across.
        @ViewBuilder
        private var horizontalColumns: some View {
            if #available(iOS 17, *) {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(columns) { column in
                            RoadmapColumnView(column: column, tint: tint)
                                .containerRelativeFrame(
                                    .horizontal,
                                    count: 4,
                                    span: 3,
                                    spacing: 16
                                )
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .scrollTargetBehavior(.viewAligned)
                .accessibilityIdentifier("feedzzie.roadmap.board")
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(columns) { column in
                            RoadmapColumnView(column: column, tint: tint)
                                .frame(width: columnWidth)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .accessibilityIdentifier("feedzzie.roadmap.board")
            }
        }

        /// Fixed column width used on iOS 16 (where `containerRelativeFrame` is
        /// unavailable), sized so ~one column plus a peek of the next is visible.
        private var columnWidth: CGFloat { 300 }
        #endif

        private var errorBinding: Binding<Bool> {
            Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        }
    }
}

// MARK: - Column

/// A single roadmap column: a colored, titled header with the idea count, then
/// the idea cards (or an empty hint).
@available(iOS 16, macOS 13, *)
private struct RoadmapColumnView: View {
    let column: RoadmapVM.Column
    let tint: Color

    private var accent: Color {
        StatusBadge.color(for: column.status)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Feedzzie.theme.spacing(12)) {
            header
            if column.ideas.isEmpty {
                Text(FZStrings.string("feedzzie.roadmap.column.empty"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(column.ideas) { idea in
                    NavigationLink(value: idea) {
                        RoadmapCard(idea: idea, tint: tint)
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("feedzzie.roadmap.column.\(column.status.rawValue)")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(accent)
                .frame(width: 8, height: 8)
            Text(StatusBadge.label(for: column.status))
                .font(.subheadline.weight(.semibold))
                .feedzzieLineLimit(1)
                .truncationMode(.tail)
            Text(column.ideas.count, format: .number)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: Feedzzie.theme.cornerRadius, style: .continuous))
                .layoutPriority(1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(StatusBadge.label(for: column.status))
        .accessibilityValue(FZStrings.format("feedzzie.roadmap.column.count", column.ideas.count))
    }
}

// MARK: - Card

/// A read-only idea card on the roadmap board: title, optional description,
/// vote count and (optional) topic. Tapping it navigates to the detail screen,
/// where the user can vote and comment. Title and description clamp to two
/// lines, except at the accessibility text sizes (``FZLineLimit``).
@available(iOS 16, macOS 13, *)
struct RoadmapCard: View {
    let idea: Idea
    let tint: Color

    private var cardRadius: CGFloat { Feedzzie.theme.cornerRadius }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(idea.title)
                .font(.subheadline.weight(.semibold))
                .feedzzieLineLimit(2)
                .multilineTextAlignment(.leading)
            if let description = idea.description, !description.isEmpty {
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .feedzzieLineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Feedzzie.theme.spacing(12))
        .background(.quaternary, in: RoundedRectangle(cornerRadius: cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: cardRadius)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: cardRadius))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("feedzzie.roadmap.card")
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Label {
                Text(idea.voteCount, format: .number).monospacedDigit()
            } icon: {
                Image(systemName: Feedzzie.theme.voteIcon)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .labelStyle(.titleAndIcon)
            .accessibilityLabel(FZStrings.format("feedzzie.vote.count", idea.voteCount))
            if let topic = idea.topic {
                Text(topic.name)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .feedzzieLineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
    }
}

@available(iOS 16, macOS 13, *)
#Preview("Roadmap") {
    NavigationStack {
        Feedzzie.RoadmapView()
    }
}
