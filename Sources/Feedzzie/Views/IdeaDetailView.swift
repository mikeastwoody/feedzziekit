import SwiftUI

extension Feedzzie {

    /// Detail screen for a single idea: its status, title and description, a
    /// wide vote button ("Vote · 43 votes", "Voted · 43 votes"), or a plain line
    /// with the number on a board whose `/config` turned votes off
    /// (``BoardAnonymousAccess``), plus a comments section and its comment count
    /// (both shown only when ``FeedzzieConfig/commentSection`` is `.show`). The
    /// bar's "…" menu offers
    /// "Report" when the app set ``FeedzzieConfig/supportEmail``, and "Block
    /// author" when the server sent who wrote the idea (``Idea/authorRef``) and
    /// this device did not send it. Reporting or blocking hides the idea on
    /// this device and closes the detail.
    ///
    /// ``FeedbackListView`` pushes this when a row is tapped, and a vote here
    /// is the board's: the row shows it when the user goes back. It is also a
    /// public entry point so integrators can deep-link to one idea, which then
    /// asks whether the user voted on it:
    ///
    /// ```swift
    /// NavigationStack { Feedzzie.IdeaDetailView(idea: idea) }
    /// ```
    ///
    /// Comments paginate, threaded replies indent one level, official replies get
    /// a "Team" badge, and posting a comment that the project moderates surfaces
    /// a "pending review" notice instead of inserting it optimistically.
    ///
    /// > Note: Targets the iOS 16 / macOS 13 floor.
    @available(iOS 16, macOS 13, *)
    public struct IdeaDetailView: View {
        @StateObject private var viewModel: IdeaDetailVM
        // The votes of an idea opened on its own (a deep link, the roadmap):
        // a board of this idea alone. Unused when a board pushed the detail.
        @StateObject private var ownBoard: FeedbackListVM
        // The board that pushed this detail, whose votes it shares.
        private let sharedBoard: FeedbackListVM?
        @ObservedObject private var anonymousAccess = BoardAnonymousAccess.shared
        @State private var draft = ""
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.dismiss) private var dismiss
        #if os(iOS)
        @FocusState private var isComposerFocused: Bool
        #endif

        /// Creates the detail screen for `idea`. `perPage` controls comment paging.
        public init(idea: Idea, perPage: Int = 20) {
            _viewModel = StateObject(wrappedValue: IdeaDetailVM(idea: idea, perPage: perPage))
            _ownBoard = StateObject(wrappedValue: FeedbackListVM(idea: idea))
            sharedBoard = nil
        }

        /// The detail of an idea `board` lists, voting on it as the board does.
        init(idea: Idea, board: FeedbackListVM, perPage: Int = 20) {
            _viewModel = StateObject(wrappedValue: IdeaDetailVM(idea: idea, perPage: perPage))
            _ownBoard = StateObject(wrappedValue: FeedbackListVM(idea: idea))
            sharedBoard = board
        }

        /// The board whose votes this detail shows and casts.
        private var board: FeedbackListVM {
            sharedBoard ?? ownBoard
        }

        private var tint: Color {
            Feedzzie.theme.primaryColor.resolve(for: colorScheme)
        }

        private var theme: FeedzzieTheme { Feedzzie.theme }

        private var showsComments: Bool {
            Feedzzie.config.commentSection == .show
        }

        public var body: some View {
            list
                .feedzzieFontDesign(theme.fontDesign)
                .feedzzieNoHyphenation()
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .tint(tint)
                .task {
                    Feedzzie.emit(.ideaDetailOpened(ideaID: viewModel.idea.id))
                    if sharedBoard == nil { await ownBoard.seedVotes() }
                    await viewModel.loadInitial()
                }
                .modifier(FZIdeaActionsMenu(idea: viewModel.idea, blockAuthor: { board.blockAuthor(of: viewModel.idea) }) { dismiss() })
                .modifier(FZBoardErrorAlert(board: board))
                .safeAreaInset(edge: .bottom) { composerBar }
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

        // MARK: - List

        private var list: some View {
            List {
                Section { ideaHeader }
                if showsComments {
                    commentsSection
                }
            }
            .listStyle(.plain)
            .accessibilityIdentifier("feedzzie.detail")
        }

        // A container of its own, so its identifier names the header and does
        // not replace the identifiers of the vote and subscribe buttons.
        var ideaHeader: some View {
            VStack(alignment: .leading, spacing: theme.spacing(20)) {
                headerInfo
                if anonymousAccess.allowsVotes {
                    FZDetailVoteButton(board: board, detail: viewModel, tint: tint)
                } else {
                    FZDetailVoteCount(board: board, idea: viewModel.idea)
                }
                if viewModel.showsSubscribeControl {
                    subscribeButton
                }
            }
            .padding(.vertical, theme.spacing(8))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("feedzzie.detail.header")
        }

        // Status + title + description + comment count, read as a single
        // VoiceOver element. The vote and subscribe buttons are deliberately
        // kept OUT of this `.combine` group so they stay independently
        // focusable/tappable by VoiceOver.
        private var headerInfo: some View {
            VStack(alignment: .leading, spacing: theme.spacing(12)) {
                // No word split: one wider than the screen lowers the size of
                // its own text.
                if Feedzzie.config.statusBadge == .show {
                    StatusBadge(viewModel.idea.status)
                        .feedzzieWholeWords([StatusBadge.wordsRun(for: viewModel.idea.status)])
                }
                Text(viewModel.idea.title)
                    .font(.title.bold())
                    .feedzzieWholeWords([FZWordsRun(text: viewModel.idea.title, font: .title.bold())])
                if let description = viewModel.idea.description, !description.isEmpty {
                    Text(description)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .feedzzieLineLimit(6)
                        .feedzzieWholeWords([FZWordsRun(text: description, font: .body)])
                }
                IdeaMetadataRow(idea: viewModel.idea)
            }
            .accessibilityElement(children: .combine)
        }

        // MARK: - Subscribe bell

        // A prominent "notify me when it ships" toggle: a bell outline in a subtle
        // tinted pill when not subscribed, a filled bell in a stronger tinted pill
        // when subscribed. The whole pill is one ≥44pt tap target that calls
        // `toggleSubscribe()`; VoiceOver reads the state-appropriate label and the
        // `.isSelected` trait conveys the subscribed state without relying on color.
        private var subscribeButton: some View {
            Button {
                Task { await viewModel.toggleSubscribe(on: board) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: viewModel.subscribed ? "bell.fill" : "bell")
                        .symbolRenderingMode(.hierarchical)
                        .imageScale(.large)
                    Text(subscribeTitle)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if viewModel.subscribed {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.bold))
                    }
                }
                .foregroundStyle(tint)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(subscribeBackground)
                .overlay {
                    if !viewModel.subscribed {
                        RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous)
                            .strokeBorder(tint.opacity(0.35), lineWidth: 1)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isTogglingSubscribe)
            .opacity(viewModel.isTogglingSubscribe ? 0.6 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: viewModel.subscribed)
            .accessibilityLabel(subscribeTitle)
            .accessibilityAddTraits(viewModel.subscribed ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("feedzzie.detail.subscribeButton")
        }

        private var subscribeTitle: String {
            viewModel.subscribed
                ? FZStrings.string("feedzzie.detail.subscribed")
                : FZStrings.string("feedzzie.detail.subscribe")
        }

        private var subscribeBackground: some View {
            RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous)
                .fill(tint.opacity(viewModel.subscribed ? 0.16 : 0.08))
        }

        // MARK: - Comments section

        @ViewBuilder
        private var commentsSection: some View {
            Section {
                commentsContent
            } header: {
                Text(FZStrings.string("feedzzie.comments.section"))
            }
        }

        @ViewBuilder
        private var commentsContent: some View {
            if viewModel.isLoadingInitial, viewModel.comments.isEmpty {
                ProgressView(FZStrings.string("feedzzie.comments.loading"))
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("feedzzie.comments.loading")
            } else if viewModel.comments.isEmpty {
                emptyComments
            } else {
                commentRows
            }
        }

        private var emptyComments: some View {
            VStack(spacing: 6) {
                Text(FZStrings.string("feedzzie.comments.empty.title"))
                    .font(.subheadline.weight(.semibold))
                Text(FZStrings.string("feedzzie.comments.empty.message"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .listRowSeparator(.hidden)
            .accessibilityIdentifier("feedzzie.comments.empty")
        }

        @ViewBuilder
        private var commentRows: some View {
            ForEach(viewModel.threadedComments) { item in
                CommentRow(
                    comment: item.comment,
                    isReply: item.isReply,
                    tint: tint
                ) {
                    viewModel.startReply(to: item.comment)
                    #if os(iOS)
                    isComposerFocused = true
                    #endif
                }
                .onAppear {
                    if viewModel.shouldLoadMore(after: item.comment) {
                        Task { await viewModel.loadMore() }
                    }
                }
            }
            if viewModel.isLoadingMore {
                HStack { Spacer(); ProgressView(); Spacer() }
                    .listRowSeparator(.hidden)
            }
        }

        // MARK: - Composer

        @ViewBuilder
        private var composerBar: some View {
            if showsComments {
                VStack(spacing: 8) {
                    if let notice = viewModel.pendingNotice {
                        pendingBanner(notice)
                    }
                    if let replyTarget = viewModel.replyingTo {
                        replyingBanner(replyTarget)
                    }
                    composerField
                }
                .padding(.horizontal, 16)
                .padding(.vertical, theme.spacing(12))
                .background(.bar)
            }
        }

        private var composerField: some View {
            HStack(alignment: .bottom, spacing: 8) {
                composerTextField
                composerSendButton
            }
        }

        private var composerTextField: some View {
            let placeholder = viewModel.replyingTo == nil
                ? FZStrings.string("feedzzie.comments.compose.placeholder")
                : FZStrings.string("feedzzie.comments.reply.placeholder")
            return TextField(placeholder, text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
                #if os(iOS)
                .focused($isComposerFocused)
                #endif
                .accessibilityIdentifier("feedzzie.comments.composeField")
        }

        @ViewBuilder
        private var composerSendButton: some View {
            if viewModel.isPosting {
                ProgressView()
                    .frame(minWidth: 44, minHeight: 44)
            } else {
                Button {
                    Task { await submit() }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(canSend ? tint : Color.secondary)
                .disabled(!canSend)
                .accessibilityLabel(FZStrings.string("feedzzie.comments.send"))
                .accessibilityIdentifier("feedzzie.comments.sendButton")
            }
        }

        private func pendingBanner(_ notice: String) -> some View {
            HStack(spacing: 8) {
                Image(systemName: "clock.badge.checkmark")
                Text(notice).font(.footnote)
                Spacer(minLength: 0)
                Button {
                    viewModel.pendingNotice = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(FZStrings.string("feedzzie.action.ok"))
            }
            .font(.footnote)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: theme.cornerRadius))
            .accessibilityIdentifier("feedzzie.comments.pendingBanner")
        }

        private func replyingBanner(_ target: Comment) -> some View {
            let name = target.authorName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = (name?.isEmpty == false)
                ? FZStrings.format("feedzzie.comments.replyingTo", name!)
                : FZStrings.string("feedzzie.comments.replyingToComment")
            return HStack(spacing: 8) {
                Image(systemName: "arrowshape.turn.up.left")
                Text(text).font(.footnote)
                Spacer(minLength: 0)
                Button {
                    viewModel.cancelReply()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(FZStrings.string("feedzzie.comments.cancelReply"))
                .accessibilityIdentifier("feedzzie.comments.cancelReply")
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("feedzzie.comments.replyingBanner")
        }

        private var canSend: Bool {
            !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !viewModel.isPosting
        }

        private func submit() async {
            let posted = await viewModel.postComment(draft)
            if posted {
                draft = ""
                #if os(iOS)
                isComposerFocused = false
                #endif
            }
        }

        private var errorBinding: Binding<Bool> {
            Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        }
    }
}

// MARK: - Metadata row

/// The idea's comment count on the detail screen, under its description.
///
/// It shows only while the comments do (``FeedzzieConfig/commentSection``):
/// with the comments hidden, "0 comments" would count something the user
/// cannot open. The status sits above the title and the votes in the vote
/// button.
@available(iOS 16, macOS 13, *)
struct IdeaMetadataRow: View {
    let idea: Idea

    var body: some View {
        if Feedzzie.config.commentSection == .show {
            commentMeta
                .feedzzieWholeWords([
                    FZWordsRun(text: Self.commentCount(of: idea), font: Self.font, systemImage: Self.systemImage, iconSpacing: Self.iconSpacing),
                ])
        }
    }

    // The icon + text pair is an explicit `HStack` (not a `Label`): a `Label`
    // under `fixedSize` dropped its title at large Dynamic Type sizes.
    private var commentMeta: some View {
        HStack(spacing: Self.iconSpacing) {
            Image(systemName: Self.systemImage)
                .accessibilityHidden(true)
            Text(Self.commentCount(of: idea))
        }
        .accessibilityElement(children: .combine)
        .font(Self.font)
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }

    private static let systemImage = "bubble.left"
    private static let iconSpacing: CGFloat = 6
    private static let font = Font.footnote

    private static func commentCount(of idea: Idea) -> String {
        FZStrings.format("feedzzie.detail.commentCount", idea.commentCount)
    }
}

@available(iOS 16, macOS 13, *)
#Preview("Detail") {
    NavigationStack {
        Feedzzie.IdeaDetailView(
            idea: Idea(
                id: "preview-1",
                title: "Add dark mode",
                description: "It would be great to have a dark theme for night use.",
                status: .underConsideration,
                voteCount: 42,
                commentCount: 3,
                createdAt: .now
            )
        )
    }
}
