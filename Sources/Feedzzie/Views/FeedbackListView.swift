import SwiftUI

extension Feedzzie {

    /// The public Feedzzie feedback board.
    ///
    /// Push it onto your app's own navigation (for instance from its About
    /// screen) after calling ``Feedzzie/configure(apiKey:environment:)``; the
    /// system's back button closes it:
    ///
    /// ```swift
    /// NavigationLink("Suggestions") {
    ///     Feedzzie.FeedbackListView()
    /// }
    /// ```
    ///
    /// It lists public ideas (with scroll-driven pagination) under status tabs
    /// ("All", "Open", "Planned", …, each with its number when the server sends
    /// it), orders them by votes or by date from the bar's sort menu, lets the
    /// user submit a new idea from the round "+" ("Suggest an idea") floating
    /// over the list at the bottom trailing corner, and supports optimistic
    /// voting. As in Apple's Journal, the list fills the screen to its bottom
    /// edge, its rows pass under the "+" while they scroll, and it ends with
    /// room for the "+", so the last row shows whole above it; its title is in
    /// the bar, inline, with the number of ideas under it (iOS 26 and later),
    /// and the tabs stay fixed under the bar on glass: nothing above the rows
    /// moves while they scroll, or while a pull on the list reloads them. All
    /// theming comes from ``Feedzzie/theme`` and behaviour from
    /// ``Feedzzie/config``.
    /// To present it modally instead, use ``FeedbackScreen``.
    ///
    /// A load of the ideas that fails is sent once more by itself when the
    /// connection dropped (as on coming back from the background). If it still
    /// fails, an empty board says why with "Try again", and a board with ideas
    /// keeps them with a discreet notice under its tabs: alerts are only for
    /// what the user did (sending an idea, voting).
    ///
    /// The board never opens blank because the server does not answer: when
    /// its first load gets no answer (no connection, a timeout, a 5xx, a 429,
    /// or a first page that does not read), it shows the ideas it last
    /// loaded, kept on this device for up to 30 days, under "Not available
    /// right now. Ideas from Nov 8." with "Try again". With no copy it says
    /// why with "Try again". A vote or an idea that gets no answer raises no
    /// alert: it stays cast, or the new-idea sheet closes saying it will be
    /// sent, and it waits on the device until the server answers, without
    /// being stored twice (``FeedbackListVM/savedCopyDate``).
    ///
    /// A pull on the list within ten seconds of the board's last load sends
    /// nothing: the ideas stay as they are and the indicator closes. A load
    /// that failed does not count, so the pull after it is sent.
    ///
    /// A new status tab or order never empties the list: it shows at once the
    /// ideas the board already knows in it and goes to the top. On a board
    /// whose "All" fits one page, loaded less than a minute ago, it sends
    /// nothing; on a longer one, a tab with no idea known yet shows a spinner
    /// while it loads. Coming back to the board within a minute of its last
    /// load (from an idea, from "My ideas") sends nothing and keeps the list
    /// where it was (``FeedbackListVM/setStatusFilter(_:)``).
    ///
    /// Ideas the user reported, and those of authors they blocked, do not show
    /// on this device. A row whose author the user can block offers "Block
    /// author" in its context menu, and while anything is hidden the sort
    /// menu offers "Show hidden ideas", which shows it all again.
    ///
    /// On a board that reviews each idea before it is public, an idea the user
    /// sends brings a notice that it arrived and will be published once
    /// reviewed, and shows on top of the board, only on this device, with an
    /// "In review" label (no votes, no actions) until it is public.
    ///
    /// The bar's person button, beside the order, pushes "My ideas": every
    /// idea sent from this device, in review, public with its votes and
    /// status, or not published.
    ///
    /// The bar's bell, on a glass of its own beside the order and "My ideas",
    /// pushes "Notifications", with the number of unread ones on a red badge:
    /// one notification for each change of an idea the user sent from this
    /// device or voted on that moved forward (planned, in progress,
    /// shipped), and of an idea they sent that was closed or found unlikely
    /// to build, each with the idea's own status and "Your idea" or "You
    /// voted", opening its detail. A notification stays unread until the
    /// user taps it, swipes it as read or marks all as read; opening the
    /// screen marks nothing. The device keeps the last status it knows of
    /// each of those ideas and the notifications, read ones for 30 days, and
    /// nothing new is sent (``FeedzzieConfig/ideaUpdates``,
    /// ``Feedzzie/ideaUpdatesCount()``).
    ///
    /// The board follows what its `/config` says of anonymous people
    /// (``BoardAnonymousAccess``). With `allow_anonymous_submissions` off it has
    /// no "+" and the list ends with no room for it, and an empty board keeps
    /// its title without asking for the first idea; a new-idea sheet already
    /// open stays open with what the user wrote. With `allow_anonymous_votes`
    /// off the rows show the vote's number as text, in the vote's place. Until
    /// `/config` answers, and if it fails, everything shows.
    ///
    /// ## Opening straight to the "new idea" form (deep links)
    ///
    /// Pass `startWithNewIdea: true` to present the submit-idea sheet
    /// automatically on first appearance — even on a cold launch. Map your app's
    /// own deep link (URL scheme, universal link, notification, Spotlight, …) to a
    /// state flag and feed it in:
    ///
    /// ```swift
    /// // e.g. after handling `myapp://feedback/new`
    /// Feedzzie.FeedbackListView(startWithNewIdea: deepLinkRequestedNewIdea)
    /// ```
    ///
    /// The flag is honoured once per view lifetime, so the sheet doesn't reopen
    /// when the user dismisses it. Feedzzie does **not** parse URLs itself — the
    /// host owns its deep-link routing and just flips this flag. The sheet does
    /// not open on a board whose `/config` has already turned
    /// `allow_anonymous_submissions` off.
    ///
    /// > Note: The whole Feedzzie SwiftUI layer targets the iOS 16 / macOS 13
    /// > floor, matching the package's API client + models.
    @available(iOS 16, macOS 13, *)
    public struct FeedbackListView: View {
        @StateObject private var viewModel: FeedbackListVM
        // Seeded from `startWithNewIdea`: SwiftUI uses a @State initial value only
        // once (on first creation), so initialising it to `true` presents the
        // sheet exactly once on a cold open. Dismissing flips it to `false` via
        // the binding and it will not reopen — no extra one-shot guard needed.
        @State private var isPresentingSubmit: Bool
        // Drives the "What's New" sheet opened from the toolbar updates bell.
        @State private var isPresentingUpdates = false
        // Pushes "My ideas" from the bar.
        @State private var isShowingMyIdeas = false
        // Pushes "Notifications" from the bar's bell.
        @State private var isShowingNotifications = false
        // The idea whose author the user is asked to confirm blocking.
        @State private var blockingAuthorOf: Idea?
        // The idea whose detail is open: it keeps its row until the detail
        // closes, even once reported or blocked.
        @State private var openIdeaID: String?
        @ObservedObject private var moderation = BoardModerationStore.shared
        @ObservedObject private var anonymousAccess = BoardAnonymousAccess.shared
        @Environment(\.colorScheme) private var colorScheme

        /// Creates the board.
        ///
        /// - Parameters:
        ///   - perPage: page size for the ideas list (default 20).
        ///   - startWithNewIdea: when `true`, the submit-idea sheet is presented
        ///     automatically on first appearance (deep-link entry point), unless
        ///     the board's `/config` has already turned
        ///     `allow_anonymous_submissions` off. Default `false`.
        public init(perPage: Int = 20, startWithNewIdea: Bool = false) {
            _viewModel = StateObject(wrappedValue: FeedbackListVM(perPage: perPage))
            _isPresentingSubmit = State(
                initialValue: startWithNewIdea && BoardAnonymousAccess.shared.allowsSubmissions
            )
        }

        /// The board of `viewModel`, which the tests' screenshots fill.
        init(viewModel: FeedbackListVM) {
            _viewModel = StateObject(wrappedValue: viewModel)
            _isPresentingSubmit = State(initialValue: false)
        }

        private var tint: Color {
            Feedzzie.theme.primaryColor.resolve(for: colorScheme)
        }

        /// The navigation title: the host's ``FeedzzieConfig/boardTitle``, or
        /// the SDK's localized "Feedback".
        var boardTitle: String {
            Feedzzie.config.resolvedBoardTitle
        }

        /// The loaded ideas without those this device keeps off the board.
        private var visibleIdeas: [Idea] {
            moderation.visible(viewModel.ideas, keeping: openIdeaID)
        }

        public var body: some View {
            // The reader moves the list to its top for a new status tab or
            // order, which no longer empties it.
            ScrollViewReader { proxy in
                board(scrollingWith: proxy)
            }
        }

        private func board(scrollingWith proxy: ScrollViewProxy) -> some View {
            // The list is the screen's root, from under the bar to the bottom
            // edge, as Journal's entries are: its tabs and its "+" are insets
            // of it, never views beside it, and the title is inline, so the
            // bar never changes height and nothing above the rows moves while
            // they scroll.
            ideaList
                .feedzzieOnChange(of: TabAndOrder(status: viewModel.statusFilter, sort: viewModel.sort)) {
                    scrollToTop(proxy)
                }
                .feedzziePinnedTopBar { topBand }
                .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
                .feedzzieFontDesign(Feedzzie.theme.fontDesign)
                .feedzzieNoHyphenation()
                .feedzzieBarTitle(boardTitle, subtitle: viewModel.ideaCountSubtitle)
                .navigationDestination(for: Idea.self) { idea in
                    Feedzzie.IdeaDetailView(idea: idea, board: viewModel)
                        .onAppear { openIdeaID = idea.id }
                        .onDisappear { if openIdeaID == idea.id { openIdeaID = nil } }
                }
                .navigationDestination(isPresented: $isShowingMyIdeas) {
                    FZMyIdeasView(board: viewModel)
                }
                .navigationDestination(isPresented: $isShowingNotifications) {
                    FZNotificationsView(board: viewModel, tint: tint)
                }
                .toolbar { updatesToolbarItem }
                // One builder, so the order is the design's: the bell on its
                // own glass, then the sort menu and "My ideas" at the trailing
                // edge, sharing one capsule from iOS 26 (as two `.toolbar`
                // modifiers they came out the other way round).
                .feedzzieBarItems(separates: viewModel.showsNotificationsBell, placement: trailingPlacement) {
                    notificationsToolbarItem
                } grouped: {
                    sortToolbarItem
                    myIdeasToolbarItem
                }
                .tint(tint)
                // On opening, and on coming back from an idea or "My ideas":
                // within a minute of the board's last load it sends nothing,
                // and the list stays where it was.
                .task {
                    Feedzzie.emit(.feedbackListOpened)
                    await viewModel.loadUnlessRecent()
                }
                // A report or block that hides the last ideas shown: fetch the
                // ones after them.
                .task(id: visibleIdeas.last?.id) {
                    await Task { await viewModel.loadMoreIfLastIdeaIsHidden() }.value
                }
                .sheet(isPresented: $isPresentingSubmit) {
                    SubmitIdeaView(viewModel: viewModel, tint: tint)
                }
                .sheet(isPresented: $isPresentingUpdates) {
                    Feedzzie.ChangelogScreen()
                }
                .modifier(FZBoardErrorAlert(board: viewModel, isActive: !isPresentingSubmit))
        }

        // MARK: - List

        // The ideas under the board's fixed band of status tabs. A tab with
        // nothing to show, still loading, or that could not load, says so in
        // place of the rows, so another tab is always a tap away. The
        // branding footer is the last row, at every text size.
        private var ideaList: some View {
            List {
                if let notice = viewModel.pendingNotice {
                    FZPendingIdeaNotice(notice: notice, tint: tint) {
                        viewModel.pendingNotice = nil
                    }
                    .listRowSeparator(.hidden)
                    .id(Self.pendingNoticeRowID)
                }
                ForEach(viewModel.pendingIdeas) { idea in
                    PendingIdeaRow(idea: idea)
                }
                ForEach(visibleIdeas) { idea in
                    NavigationLink(value: idea) {
                        IdeaRow(idea: idea, viewModel: viewModel, tint: tint)
                    }
                    .modifier(FZBlockAuthorMenu(canBlock: moderation.canBlockAuthor(of: idea)) {
                        blockingAuthorOf = idea
                    })
                    // No per-row `GET /votes` probe here: it fanned out one
                    // request per visible row (429 risk). Voted state is now
                    // seeded via POST /api/widget/votes/batch when a page loads,
                    // and reconciled optimistically in `toggleVote` via 409/404.
                    // The last row shown also loads more, in case the ideas
                    // after it are all hidden.
                    .onAppear {
                        if viewModel.shouldLoadMore(after: idea) || idea.id == visibleIdeas.last?.id {
                            Task { await viewModel.loadMore() }
                        }
                    }
                }
                if showsStateInPlaceOfRows {
                    stateRow
                }
                if viewModel.isLoadingMore {
                    loadMoreFooter
                }
                FeedzzieBrandingFooter()
                    .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .accessibilityIdentifier("feedzzie.list")
            // On the list and nowhere above it: a scroll view under a
            // `refreshable` with no vertical scroll view above it takes a
            // refresh control of its own, and the tabs' row would too. Its
            // control fires after 30 pt of a pull that starts on the row,
            // moves the tabs below the row's own edge with its spinner in
            // their place, and lets the pull scroll on both axes. The row
            // itself ignores a pull's sideways drift (`FZStatusTabBar`). A
            // pull within ten seconds of the board's last load sends nothing
            // and ends at once (`FeedbackListVM.refresh()`).
            .refreshable { await Task { await viewModel.refresh() }.value }
            .feedzzieBlockAuthorAlert(isPresented: blockBinding) {
                if let idea = blockingAuthorOf { viewModel.blockAuthor(of: idea) }
                blockingAuthorOf = nil
            }
        }

        /// The status tab and order shown: a new one moves the list to its
        /// top.
        private struct TabAndOrder: Equatable {
            let status: IdeaStatus?
            let sort: IdeaSort
        }

        /// The id of the row of the notice that an idea sent awaits review.
        private static let pendingNoticeRowID = "feedzzie.list.pendingNoticeRow"

        /// Moves the list to its first row, with no animation, as the board
        /// did when a new tab emptied it: the rows of a new tab or order
        /// start at the top, and none near the end of the list it leaves asks
        /// for a next page. A list with no row is at its top already.
        private func scrollToTop(_ proxy: ScrollViewProxy) {
            let first: String? = viewModel.pendingNotice != nil
                ? Self.pendingNoticeRowID
                : viewModel.pendingIdeas.first?.id ?? visibleIdeas.first?.id
            guard let first else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                proxy.scrollTo(first, anchor: .top)
            }
        }

        /// Whether the board has no rows to show, so its state (loading,
        /// empty, a failed load) takes their place.
        private var showsStateInPlaceOfRows: Bool {
            visibleIdeas.isEmpty && viewModel.pendingIdeas.isEmpty && viewModel.pendingNotice == nil
        }

        // The band fixed under the bar: the status tabs, each on its glass,
        // and, when a load failed with ideas on screen, its notice. The rows
        // pass under it: from iOS 26 faded by the bar's scroll edge effect,
        // with no background; before, behind the bar's material.
        private var topBand: some View {
            VStack(spacing: 4) {
                FZStatusTabBar(tabs: viewModel.statusTabs, selected: viewModel.statusFilter, tint: tint) { status in
                    guard status != viewModel.statusFilter else { return }
                    Task { await viewModel.setStatusFilter(status) }
                }
                .frame(maxWidth: .infinity)
                if let savedAt = viewModel.savedCopyDate {
                    FZLoadFailureNotice(message: FZSavedCopyNotice.text(savedAt: savedAt), identifier: "feedzzie.list.savedCopyNotice") {
                        Task { await viewModel.retryLoad() }
                    }
                    .dynamicTypeSize(...FZStatusTabBar.largestTextSize)
                    .padding(.horizontal, 16)
                } else if viewModel.loadErrorMessage != nil, !showsStateInPlaceOfRows {
                    FZLoadFailureNotice {
                        Task { await viewModel.retryLoad() }
                    }
                    .dynamicTypeSize(...FZStatusTabBar.largestTextSize)
                    .padding(.horizontal, 16)
                }
            }
            .padding(.vertical, 4)
        }

        // Loading, empty and a failed load take the place of the rows; the
        // board, its tabs and the "+" stay around them.
        @ViewBuilder
        private var stateRow: some View {
            Group {
                if viewModel.isLoadingInitial {
                    loadingState
                } else if let reason = viewModel.loadErrorMessage, viewModel.savedCopyDate == nil {
                    loadFailureState(reason: reason)
                } else {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity, minHeight: 240)
            .listRowSeparator(.hidden)
        }

        private var loadingState: some View {
            ProgressView(FZStrings.string("feedzzie.list.loading"))
                .accessibilityIdentifier("feedzzie.list.loading")
        }

        // "All" invites the first idea, on a board that takes one from an
        // anonymous person; a status tab says it has none.
        private var emptyState: some View {
            let title = FZStrings.string(viewModel.statusFilter == nil ? "feedzzie.list.empty.title" : "feedzzie.list.empty.tab")
            let invitesAnIdea = viewModel.statusFilter == nil && anonymousAccess.allowsSubmissions
            let message = invitesAnIdea ? FZStrings.string("feedzzie.list.empty.message") : nil
            return VStack(spacing: 12) {
                Image(systemName: "lightbulb")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                    .feedzzieWholeWords([FZWordsRun(text: title, font: .headline)])
                if let message {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .feedzzieWholeWords([FZWordsRun(text: message, font: .subheadline)])
                }
            }
            .multilineTextAlignment(.center)
            .padding(32)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("feedzzie.list.empty")
        }

        // Why the ideas could not load, and "Try again": never an alert.
        private func loadFailureState(reason: String) -> some View {
            let title = FZStrings.string("feedzzie.list.loadError.title")
            let retry = FZStrings.string("feedzzie.action.retry")
            return VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                    .feedzzieWholeWords([FZWordsRun(text: title, font: .headline)])
                Text(reason)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .feedzzieWholeWords([FZWordsRun(text: reason, font: .subheadline)])
                FZFilledButton(title: retry, tint: tint) {
                    Task { await viewModel.retryLoad() }
                }
                .accessibilityIdentifier("feedzzie.list.retry")
                // The capsule's own margins around its title.
                .feedzzieWholeWords([FZWordsRun(text: retry, font: .body.weight(.semibold), padding: 14)])
                .padding(.top, 4)
            }
            .multilineTextAlignment(.center)
            .padding(32)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("feedzzie.list.loadError")
        }

        private var loadMoreFooter: some View {
            HStack {
                Spacer()
                ProgressView()
                Spacer()
            }
            .listRowSeparator(.hidden)
        }

        // MARK: - Suggest an idea

        // The round "+" floating over the list at the bottom trailing corner,
        // within the thumb's reach, as in Journal, alone at the bottom: the
        // branding footer is the list's last row. The inset has no
        // background: the rows pass under the "+" while they scroll, and the
        // list ends with room for it and its margins, so at its end the
        // branding footer, the last idea, a failed load and the empty board
        // show whole above it, at any text size. On a board that takes no idea
        // from an anonymous person there is no "+", and the inset, empty, takes
        // no room.
        @ViewBuilder
        private var bottomBar: some View {
            if anonymousAccess.allowsSubmissions {
                FZNewIdeaButton(title: FZStrings.string("feedzzie.list.newIdea"), tint: tint) {
                    isPresentingSubmit = true
                }
                .padding(.trailing, 20)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }

        // MARK: - Toolbar

        private var trailingPlacement: ToolbarItemPlacement {
            #if os(iOS)
            .topBarTrailing
            #else
            .automatic
            #endif
        }

        // MARK: - In-app updates bell

        // A bell that appears in the bar only when the closed loop is on and
        // the user has pending updates (ideas they followed that just
        // shipped). Tapping opens the "What's New" changelog and marks the
        // current set seen, so the badge clears deterministically. Hidden
        // entirely at zero to keep the bar clean.
        @ToolbarContentBuilder
        private var updatesToolbarItem: some ToolbarContent {
            if viewModel.showsUpdatesBell {
                ToolbarItem(placement: trailingPlacement) {
                    Button {
                        isPresentingUpdates = true
                        viewModel.markUpdatesSeen()
                    } label: {
                        updatesBell
                    }
                    .accessibilityLabel(FZStrings.string("feedzzie.updates.title"))
                    .accessibilityValue(FZStrings.format("feedzzie.updates.count", viewModel.pendingUpdatesCount))
                    .accessibilityIdentifier("feedzzie.list.updates")
                }
            }
        }

        // The count sits inline beside the bell (an overlaid badge would clip
        // against the navigation bar); the `.numericText` transition animates it.
        private var updatesBell: some View {
            HStack(spacing: 4) {
                Image(systemName: "bell.badge")
                    .symbolRenderingMode(.hierarchical)
                Text(viewModel.pendingUpdatesCount, format: .number)
                    .font(.footnote.weight(.bold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .foregroundStyle(tint)
        }

        // MARK: - Notifications

        // The bell, on a glass of its own before the capsule of the order and
        // "My ideas", with the number of unread notifications on a red badge;
        // gone while the host turns notifications off.
        @ToolbarContentBuilder
        private var notificationsToolbarItem: some ToolbarContent {
            if viewModel.showsNotificationsBell {
                FZNotificationsBellItem(
                    unread: viewModel.unreadNotificationsCount,
                    tint: tint,
                    placement: trailingPlacement,
                    isModernOS: FZAdaptive.isModernOS
                ) {
                    isShowingNotifications = true
                }
            }
        }

        // MARK: - Sort

        // A discreet menu at the bar's trailing edge: the order, checked, and
        // "Show hidden ideas" while anything is hidden on this device.
        private var sortToolbarItem: some ToolbarContent {
            ToolbarItem(placement: trailingPlacement) {
                Menu {
                    Picker(FZStrings.string("feedzzie.sort.title"), selection: sortBinding) {
                        Text(FZStrings.string("feedzzie.sort.top")).tag(IdeaSort.top)
                        Text(FZStrings.string("feedzzie.sort.recent")).tag(IdeaSort.recent)
                    }
                    .pickerStyle(.inline)
                    if moderation.hasHiddenIdeas {
                        Divider()
                        Button {
                            moderation.showHiddenIdeas()
                        } label: {
                            Label(FZStrings.string("feedzzie.hidden.show"), systemImage: "eye")
                        }
                        .accessibilityIdentifier("feedzzie.list.showHidden")
                    }
                } label: {
                    Label(FZStrings.string("feedzzie.sort.title"), systemImage: "arrow.up.arrow.down")
                }
                .accessibilityIdentifier("feedzzie.list.sort")
            }
        }

        // MARK: - My ideas

        // At the bar's trailing edge, after the order, as the design draws
        // it: from iOS 26 the two share one glass capsule.
        private var myIdeasToolbarItem: some ToolbarContent {
            ToolbarItem(placement: trailingPlacement) {
                Button {
                    isShowingMyIdeas = true
                } label: {
                    Label(FZStrings.string("feedzzie.myIdeas.title"), systemImage: "person.crop.circle")
                }
                .accessibilityIdentifier("feedzzie.list.myIdeas")
            }
        }

        private var sortBinding: Binding<IdeaSort> {
            Binding(
                get: { viewModel.sort },
                set: { sort in
                    guard sort != viewModel.sort else { return }
                    Task { await viewModel.setSort(sort) }
                }
            )
        }

        private var blockBinding: Binding<Bool> {
            Binding(
                get: { blockingAuthorOf != nil },
                set: { if !$0 { blockingAuthorOf = nil } }
            )
        }
    }
}

// MARK: - Ideas awaiting review

/// The notice an idea awaiting review brings: it arrived and will be published
/// once reviewed. Dismissible, as the comments' own notice is.
@available(iOS 16, macOS 13, *)
struct FZPendingIdeaNotice: View {
    let notice: String
    let tint: Color
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "clock.badge.checkmark")
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(notice)
                .fixedSize(horizontal: false, vertical: true)
                .feedzzieWholeWords([FZWordsRun(text: notice, font: .subheadline)])
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(FZStrings.string("feedzzie.action.ok"))
        }
        .font(.subheadline)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: Feedzzie.theme.cornerRadius))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedzzie.list.pendingNotice")
    }
}

/// An idea this device sent that awaits review: in the vote's place a dashed
/// "Yours", then its title, description and an "In review" label, with no vote
/// and no detail to open.
@available(iOS 16, macOS 13, *)
struct PendingIdeaRow: View {
    let idea: PendingIdea

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Feedzzie.theme.cornerRadius, style: .continuous)
    }

    var body: some View {
        FZVoteRowLayout {
            Text(FZStrings.string("feedzzie.ideas.yours"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(4)
                .frame(minWidth: 52, minHeight: 60)
                .overlay { shape.strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])) }
            VStack(alignment: .leading, spacing: 4) {
                Text(idea.title)
                    .font(.headline)
                    .feedzzieLineLimit(2)
                    .feedzzieWholeWords([FZWordsRun(text: idea.title, font: .headline)])
                if let description = idea.description, !description.isEmpty {
                    Text(description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .feedzzieLineLimit(2)
                        .feedzzieWholeWords([FZWordsRun(text: description, font: .subheadline)])
                }
                FZInReviewLabel()
                    .feedzzieWholeWords([FZInReviewLabel.wordsRun])
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, Feedzzie.theme.spacing(8))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("feedzzie.list.pendingRow")
    }
}

/// "In review", on the label colours of an idea awaiting review
/// (``FZPalette/inReview``): legible in light and dark, whatever the host's
/// accent.
@available(iOS 16, macOS 13, *)
struct FZInReviewLabel: View {
    /// The clock before the words: on the board's row; "My ideas", as its
    /// design draws it, has none.
    var showsIcon = true

    var body: some View {
        let colors = FZPalette.inReview
        HStack(spacing: Self.iconSpacing) {
            if showsIcon {
                Image(systemName: Self.systemImage)
                    .accessibilityHidden(true)
            }
            Text(FZStrings.string("feedzzie.ideas.inReview"))
        }
        .font(Self.font)
        .foregroundStyle(colors.ink)
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.vertical, 3)
        .background(
            colors.fill,
            in: RoundedRectangle(cornerRadius: Feedzzie.theme.cornerRadius, style: .continuous)
        )
    }

    private static let systemImage = "clock"
    private static let iconSpacing: CGFloat = 4
    private static let font = Font.footnote.weight(.semibold)
    private static let horizontalPadding: CGFloat = 10

    /// The label in its font, with its clock and margins, for measuring its
    /// widest word (``View/feedzzieWholeWords(_:)``).
    static var wordsRun: FZWordsRun {
        wordsRun(showsIcon: true)
    }

    /// The label in its font and margins, with its clock or without it.
    static func wordsRun(showsIcon: Bool) -> FZWordsRun {
        FZWordsRun(
            text: FZStrings.string("feedzzie.ideas.inReview"),
            font: font,
            padding: horizontalPadding,
            systemImage: showsIcon ? systemImage : nil,
            iconSpacing: showsIcon ? iconSpacing : 0
        )
    }
}

// MARK: - Row

/// A single idea row: the vote on the left with its number, then the title,
/// a two-line description and the status badge; the list's disclosure chevron
/// follows. On a board whose `/config` turned votes off, the number stands in
/// the vote's place as text (``FZReadOnlyVoteCount``).
///
/// Title and description clamp to two lines, except at the accessibility text
/// sizes, where they wrap in full (``FZLineLimit``). No word is split: when
/// one does not fit beside the vote, the vote goes above the texts
/// (``FZVoteRowLayout``), and one wider than the whole row lowers the size of
/// its own text (the title, the description, or the status and topic) until
/// it fits (``View/feedzzieWholeWords(_:)``).
@available(iOS 16, macOS 13, *)
struct IdeaRow: View {
    let idea: Idea
    @ObservedObject var viewModel: FeedbackListVM
    let tint: Color
    @ObservedObject var anonymousAccess = BoardAnonymousAccess.shared

    var body: some View {
        FZVoteRowLayout {
            if anonymousAccess.allowsVotes {
                VoteButton(
                    count: idea.voteCount,
                    isVoted: viewModel.hasVoted(idea),
                    tint: tint
                ) {
                    Task { await viewModel.toggleVote(idea) }
                }
            } else {
                FZReadOnlyVoteCount(count: idea.voteCount)
            }

            textColumn
        }
        .padding(.vertical, Feedzzie.theme.spacing(8))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedzzie.list.row")
    }

    private var textColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(idea.title)
                .font(.headline)
                .feedzzieLineLimit(2)
                .feedzzieWholeWords([FZWordsRun(text: idea.title, font: .headline)])
            if let description = idea.description, !description.isEmpty {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .feedzzieLineLimit(2)
                    .feedzzieWholeWords([FZWordsRun(text: description, font: .subheadline)])
            }
            metadata
        }
        .accessibilityElement(children: .combine)
    }

    // The status's and topic's words in their fonts: they share a size, as
    // whether they share a line depends on both.
    private var metadataRuns: [FZWordsRun] {
        var runs: [FZWordsRun] = []
        if Feedzzie.config.statusBadge == .show {
            runs.append(StatusBadge.wordsRun(for: idea.status))
        }
        if let topic = idea.topic {
            runs.append(FZWordsRun(text: topic.name, font: .caption2))
        }
        return runs
    }

    // Badge and topic share a line while they fit; at large Dynamic Type sizes
    // they stack instead of squeezing either into an ellipsis. The horizontal
    // variant is pinned to its ideal width so `ViewThatFits` can tell it does
    // not fit (the detail screen's metadata row does the same).
    private var metadata: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { metadataItems }
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) { metadataItems }
        }
        .feedzzieWholeWords(metadataRuns)
        .padding(.top, 4)
    }

    @ViewBuilder
    private var metadataItems: some View {
        if Feedzzie.config.statusBadge == .show {
            StatusBadge(idea.status)
        }
        if let topic = idea.topic {
            Text(topic.name)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .feedzzieLineLimit(1)
        }
    }
}

// MARK: - A value that changes

@available(iOS 16, macOS 13, *)
extension View {
    /// Runs `action` when `value` changes, on every system the package
    /// supports: the form of iOS 17 and macOS 14, and the one before it.
    @ViewBuilder
    func feedzzieOnChange<Value: Equatable>(of value: Value, _ action: @escaping () -> Void) -> some View {
        if #available(iOS 17, macOS 14, *) {
            onChange(of: value) { action() }
        } else {
            onChange(of: value) { _ in action() }
        }
    }
}

// MARK: - Errors

/// The failures of what the user did on a board (sending an idea, voting) in
/// an alert, on the board, on a detail that votes through it and on the
/// new-idea sheet: a board under a pushed detail cannot show its own alert, one
/// under a sheet would close the sheet to show it, and a board of the idea
/// alone has no view of its own. A failed load of the ideas never comes here
/// (``FeedbackListVM/loadErrorMessage``).
@available(iOS 16, macOS 13, *)
struct FZBoardErrorAlert: ViewModifier {
    @ObservedObject var board: FeedbackListVM
    /// Whether this view shows the alert: the board leaves it to the new-idea
    /// sheet while that is open.
    var isActive = true

    func body(content: Content) -> some View {
        content.alert(
            FZStrings.string("feedzzie.error.title"),
            isPresented: Binding(
                get: { isActive && board.errorMessage != nil },
                set: { if !$0 { board.errorMessage = nil } }
            ),
            presenting: board.errorMessage
        ) { _ in
            Button(FZStrings.string("feedzzie.action.ok"), role: .cancel) {
                board.errorMessage = nil
            }
        } message: { Text($0) }
    }
}

@available(iOS 16, macOS 13, *)
#Preview("List") {
    NavigationStack {
        Feedzzie.FeedbackListView()
    }
}
