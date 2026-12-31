import Foundation
import os

/// Drives ``Feedzzie.FeedbackListView``: loads paginated ideas, submits new
/// ideas, and toggles votes optimistically.
///
/// The view model is `@MainActor`-isolated so its observable state is mutated
/// only on the main thread; it reaches the network layer through the actor
/// ``FeedzzieAPIClient`` exposed by ``Feedzzie/requireRuntime()``. No method
/// throws — a failed action of the user (sending an idea, voting) is surfaced
/// into ``errorMessage`` and a failed load of the ideas into
/// ``loadErrorMessage`` (user-facing strings), so the View never has to handle
/// errors itself.
///
/// > Note: This is an `ObservableObject` (the UI-driving state is `@Published`),
/// > so it works from the iOS 16 / macOS 13 floor the package targets.
@available(iOS 16, macOS 13, *)
@MainActor
public final class FeedbackListVM: ObservableObject {
    // MARK: - Observable state

    /// The ideas of the status tab and order shown, in the server's order.
    ///
    /// A new status tab or order never empties them: they become at once
    /// the ones the board already knows in that tab, in the server's order,
    /// until its first page arrives (``setStatusFilter(_:)``).
    @Published public private(set) var ideas: [Idea] = []

    /// Per-idea voted flag, keyed by `idea.id`. Populated optimistically by
    /// ``toggleVote(_:)`` (and reconciled against the server on 409/404); the
    /// list no longer pre-probes `GET /votes` per row.
    @Published public private(set) var votedByIdeaID: [String: Bool] = [:]

    /// The vote counts of ideas voted on here that the board neither lists
    /// nor knows (a detail opened on its own), keyed by `idea.id`
    /// (``voteCount(of:)``).
    @Published private var unlistedVoteCounts: [String: Int] = [:]

    /// Per-idea subscribed flag, keyed by `idea.id`. Seeded per page via
    /// `POST /api/widget/subscriptions/batch` (alongside ``votedByIdeaID``) and
    /// updated when ``FeedzzieConfig/autoSubscribeOnVote`` triggers a subscribe
    /// or an idea's detail toggles its bell.
    /// Stays empty while ``FeedzzieConfig/closedLoop`` is
    /// ``FeedzzieConfig/Visibility/hide``.
    @Published private(set) var subscribedByIdeaID: [String: Bool] = [:]

    /// `true` while the first page of the status tab and order shown loads
    /// (the board shows a spinner then, unless it has rows to show).
    ///
    /// A load the board runs behind ideas it already shows, on a board whose
    /// "All" fits one page and was loaded more than a minute ago
    /// (``FZBoardFreshness``), leaves it `false`.
    @Published public private(set) var isLoadingInitial = false

    /// `true` while a `loadMore()` page request is in flight (footer spinner).
    @Published public private(set) var isLoadingMore = false

    /// `true` while a `submitIdea` request is in flight.
    @Published public private(set) var isSubmitting = false

    /// User-facing error message for the most recent failed action of the
    /// user (sending an idea, voting), or `nil`. The board shows it in an
    /// alert. A failed load of the ideas is not here: see
    /// ``loadErrorMessage``.
    @Published public var errorMessage: String?

    /// Why the ideas could not be loaded, user-facing, when a load failed even
    /// after the client sent it once more; `nil` once a load starts again.
    /// The board never shows it in an alert: on an empty board it is the
    /// state in the rows' place, with "Try again"; with ideas on screen, which
    /// a failed load keeps, a discreet notice under the status tabs.
    @Published public private(set) var loadErrorMessage: String?

    /// When the board's saved copy loaded, while its rows come from it; `nil`
    /// otherwise.
    ///
    /// When the board's first load gets no answer (no connection, a timeout,
    /// a 5xx, a 429, or a response that does not read) before the board has
    /// loaded any idea, ``ideas`` holds the board's last first page of "All"
    /// by "Most voted", kept on this device for up to 30 days, filtered and
    /// ordered here for the status tab and order chosen, and ``counts`` its
    /// tabs' numbers; ``loadErrorMessage`` still says why the load failed.
    /// The board says "Not available right now. Ideas from Nov 8." with "Try
    /// again". A load that succeeds puts the server's rows back and sets this
    /// to `nil`; a server that refuses the board (401, 403, 404) forgets the
    /// copy.
    @Published public private(set) var savedCopyDate: Date?

    /// Whether more pages remain to load.
    @Published public private(set) var hasMore = false

    /// The active status filter, or `nil` for "all statuses". Set via
    /// ``setStatusFilter(_:)``. ``loadMore()`` passes it to
    /// `GET /api/widget/ideas` as `?status=<rawValue>`, and so does
    /// ``loadInitial()`` on a board whose "All" does not fit one page. On a
    /// board whose "All" fits one page, ``loadInitial()`` asks for "All"
    /// whatever the tab, and the tab's ideas come from it.
    @Published public private(set) var statusFilter: IdeaStatus?

    /// The order of the ideas: the most voted first (the default) or the most
    /// recent. Set via ``setSort(_:)``; every page asks for it.
    @Published public private(set) var sort: IdeaSort = .top

    /// How many ideas the board shows in all and in each status, from the last
    /// page loaded: the status tabs' numbers. `nil` until a page loads, and
    /// from a server that does not send them.
    @Published public private(set) var counts: IdeaCounts?

    /// Number of "updates" for the in-app badge: ideas the user followed that
    /// have since shipped and not yet been seen. Refreshed best-effort by
    /// ``loadPendingUpdates()`` (called from ``loadInitial()``) and cleared by
    /// ``markUpdatesSeen()`` when the user opens the changelog.
    @Published private(set) var pendingUpdatesCount: Int = 0

    /// "Notifications": one for each change of an idea the user sent from
    /// this device or voted on, newest first, read or unread
    /// (``FZIdeaNotification``). The bar's bell opens them and shows how many
    /// are unread (``unreadNotificationsCount``). Opening them marks nothing:
    /// a notification is read when the user taps it, swipes it as read, or
    /// marks all as read.
    ///
    /// Found when the board opens, from what the device knows, and after a
    /// page of ideas loads: its rows, and once a minute at most the followed
    /// ideas it did not list, asked by id (``FZIdeaUpdatesReader``). A new
    /// status tab or order that loads nothing finds nothing, and a load that
    /// fails changes nothing. Empty while ``FeedzzieConfig/ideaUpdates`` is
    /// ``FeedzzieConfig/Visibility/hide``.
    @Published private(set) var notifications: [FZIdeaNotification] = []

    /// The ideas this device sent that await the team's review, newest first,
    /// shown above the board with an "In review" label until the server lists
    /// them, says they are approved or gone, or they expire
    /// (``PendingIdeaStore``). Empty while a status filter is on.
    @Published public private(set) var pendingIdeas: [PendingIdea] = []

    /// Set when an idea this device sent awaits review, so the board can say it
    /// arrived and will be published once reviewed (comments do the same with
    /// ``IdeaDetailVM/pendingNotice``). Also set when an idea that got no
    /// answer, or a 409, was saved on this device to be sent later. `nil`
    /// otherwise; the board clears it when dismissed.
    @Published public var pendingNotice: String?

    // MARK: - Pagination bookkeeping

    private let perPage: Int
    private var nextPage = 1
    /// Whether the load that failed last was a next page, which
    /// ``retryLoad()`` asks for again, rather than the first.
    private var failedLoadWasNextPage = false
    /// Counts the board's changes of status filter or order: a page that
    /// arrives after one belongs to the board before it and is dropped.
    private var generation = 0
    /// Every idea the board loaded in this session, by id, as it shows it
    /// now: a vote cast here, or a new idea sent from here, included. A new
    /// status tab or order shows at once the ones in it, never an empty board
    /// while they are known. In memory only, for as long as the board.
    private var knownIdeas: [String: Idea] = [:]
    /// The ids of the whole board, when its first page of "All" held them
    /// all (`hasMore` false), with the ideas sent from here since: every
    /// status tab and order is then that page, filtered and ordered here, and
    /// one load of "All" refreshes them all. `nil` for a board that does not
    /// fit one page, and before "All" loads.
    private var wholeBoardIDs: [String]?
    /// Whether the board's last successful first page is younger than a
    /// minute: then a return to the board, or a new tab or order on a whole
    /// board, loads nothing (``loadUnlessRecent()``).
    private var freshness = FZBoardFreshness()
    /// On a board that does not fit one page, what it knows of each status
    /// tab and order it showed: their ids, pages and the age of their first
    /// page. Coming back to one shows its pages again, and within the minute
    /// loads nothing. Empty on a whole board.
    private var tabs = FZBoardTabCache()
    /// `true` while a first page loads behind the ideas on screen, with no
    /// spinner (``isLoadingInitial`` stays `false`).
    private var isLoadingInBackground = false
    /// IDs whose voted state has already been requested, to avoid re-fetching.
    private var votedStateRequested: Set<String> = []
    /// IDs whose subscribed state has already been requested (mirrors the above).
    private var subscribedStateRequested: Set<String> = []
    /// IDs whose voted flag and count show a vote waiting to be sent, drawn
    /// here rather than told by the server, or whose vote a re-send this
    /// board did not drive gave the server: a page that loads asks the server
    /// for them again.
    private var drawnUnsentVotes: Set<String> = []
    /// IDs whose vote request is on its way now, from a tap or a re-send:
    /// their flag is not the server's yet.
    private var votesInFlight: Set<String> = []
    /// Counts the votes the server took from this board, in order: a page
    /// asked for before one of them may not count it yet.
    private var votesTakenHere = 0
    /// The number, in ``votesTakenHere``, of the last vote the server took
    /// from this board on each idea, by id.
    private var lastVoteTakenHere: [String: Int] = [:]
    /// The idea ids counted in the last ``loadPendingUpdates()`` — cached so
    /// ``markUpdatesSeen()`` can clear them deterministically without re-fetching.
    private var pendingUpdateIDs: [String] = []
    /// Holds back a pull to refresh while the board's first page loaded
    /// successfully less than ``FZRefreshCooldown/interval`` ago
    /// (``refresh()``).
    private var refreshCooldown = FZRefreshCooldown()

    /// This device's reported ideas, blocked authors, sent ideas and agreed
    /// rules: a sent idea is recorded here so it never offers "Block author".
    private let moderation: BoardModerationStore

    /// This device's ideas awaiting review.
    private let pendingStore: PendingIdeaStore

    /// Every idea this device sent, for "My ideas": an idea sent here is
    /// recorded, in review or public.
    private let sentStore: SentIdeaStore

    /// The board's saved copy, shown when its first load gets no answer.
    private let boardCopy: BoardCopyStore

    /// The votes and ideas that got no answer, sent again later.
    private let unsent: UnsentWritesStore

    /// Whether the board's `/config` asks for a description with each idea.
    private let descriptionRequirement: BoardDescriptionRequirement

    /// The ideas followed for "Notifications", and their notifications.
    private let ideaUpdatesReader: FZIdeaUpdatesReader

    /// Tells the developer integrating the board what to change: the console,
    /// or a test's record.
    private let developerLog: (String) -> Void

    /// - Parameter perPage: page size for `GET /api/widget/ideas` (default 20).
    public init(perPage: Int = 20) {
        self.perPage = perPage
        self.moderation = .shared
        self.pendingStore = .shared
        self.sentStore = .shared
        self.boardCopy = .shared
        self.unsent = .shared
        self.descriptionRequirement = .shared
        self.ideaUpdatesReader = .shared
        self.developerLog = Self.logToConsole
    }

    /// A board of `idea` alone (``showOnly(_:)``).
    convenience init(idea: Idea) {
        self.init(perPage: 1)
        showOnly(idea)
    }

    // MARK: - Testability seam (internal only — not part of the public API)

    /// The injected client + anonymous id used by the test seam init.
    /// Non-nil when the VM was created via the test init; nil when using
    /// ``Feedzzie/requireRuntime()`` (the normal path).
    private var _injectedClient: FeedzzieAPIClient?
    private var _injectedAnonymousID: String?
    /// Injected local store (tests). Non-nil only when created via the test init.
    private var _injectedStore: SubscriptionStore?

    /// **Test-only init** — injects a pre-configured `FeedzzieAPIClient` and
    /// anonymous id (and optionally a local store) so the VM can be exercised
    /// without a live `Feedzzie.runtime`. Without an injected `moderation`
    /// store it keeps one in memory, so no test writes to the real one. The
    /// public ``init(perPage:)`` is unchanged; this seam is `internal`. The
    /// same goes for the `pendingIdeas` and `sentIdeas` stores, the board's
    /// saved copy (`boardCopy`), the writes waiting to be sent again
    /// (`unsent`), what `/config` said of the description
    /// (`descriptionRequirement`, not required unless injected), the ideas
    /// followed for "Notifications" (`ideaUpdates`, in memory, with
    /// the `sentIdeas` and `moderation` stores and the clock `now`, unless
    /// injected), `developerLog` and `now`, the clock of the pull to
    /// refresh's wait (``FZRefreshCooldown``) and of the board's minute
    /// (``FZBoardFreshness``).
    internal init(
        client: FeedzzieAPIClient,
        anonymousID: String,
        store: SubscriptionStore? = nil,
        moderation: BoardModerationStore? = nil,
        pendingIdeas: PendingIdeaStore? = nil,
        sentIdeas: SentIdeaStore? = nil,
        boardCopy: BoardCopyStore? = nil,
        unsent: UnsentWritesStore? = nil,
        descriptionRequirement: BoardDescriptionRequirement? = nil,
        ideaUpdates: FZIdeaUpdatesReader? = nil,
        developerLog: ((String) -> Void)? = nil,
        now: (() -> ContinuousClock.Instant)? = nil,
        perPage: Int = 20
    ) {
        self.perPage = perPage
        self._injectedClient = client
        self._injectedAnonymousID = anonymousID
        self._injectedStore = store
        let moderation = moderation ?? BoardModerationStore(defaults: nil)
        let pendingStore = pendingIdeas ?? PendingIdeaStore(defaults: nil)
        let sentStore = sentIdeas ?? SentIdeaStore(defaults: nil)
        self.moderation = moderation
        self.pendingStore = pendingStore
        self.sentStore = sentStore
        self.boardCopy = boardCopy ?? BoardCopyStore(defaults: nil)
        self.unsent = unsent ?? UnsentWritesStore(defaults: nil)
        self.descriptionRequirement = descriptionRequirement ?? BoardDescriptionRequirement()
        self.ideaUpdatesReader = ideaUpdates ?? FZIdeaUpdatesReader(
            store: IdeaUpdateStore(defaults: nil),
            sent: sentStore,
            pending: pendingStore,
            moderation: moderation,
            clock: now ?? { ContinuousClock().now }
        )
        self.developerLog = developerLog ?? Self.logToConsole
        if let now {
            self.refreshCooldown = FZRefreshCooldown(now: now)
            self.freshness = FZBoardFreshness(now: now)
            self.tabs = FZBoardTabCache(now: now)
        }
    }

    /// Whether the board's saved copy and its writes waiting to be sent are
    /// written to a suite: never for the test seam's board.
    var storesPersist: (boardCopy: Bool, unsent: Bool) {
        (boardCopy.persists, unsent.persists)
    }

    /// Resolves the client to use: injected (tests) or from the live runtime.
    private func resolveClient() throws -> (client: FeedzzieAPIClient, anonymousID: String) {
        if let client = _injectedClient, let anonID = _injectedAnonymousID {
            return (client, anonID)
        }
        let runtime = try Feedzzie.requireRuntime()
        return (runtime.client, runtime.anonymousID)
    }

    /// Resolves the local subscription store: injected (tests) or from the live
    /// runtime. `nil` when neither is available — pending-updates work then
    /// no-ops (and, crucially, issues no changelog fetch).
    private func resolveStore() -> SubscriptionStore? {
        _injectedStore ?? Feedzzie.runtime?.store
    }

    // MARK: - Loading

    /// Loads (or reloads) the first page, replacing any existing ideas, and the
    /// pages after it while the last loaded idea is hidden on this device. A
    /// load cancelled before it ends (the view that ran it went away) leaves
    /// the ideas as they were, with no error. A load that fails leaves them
    /// too, with the failure in ``loadErrorMessage``; one that gets no answer
    /// before the board has loaded any idea shows the board's saved copy
    /// (``savedCopyDate``). A load that succeeds sends again the votes and
    /// ideas that got no answer before.
    ///
    /// On a board whose "All" fits one page, the page it loads is "All",
    /// whatever status tab is shown: the tab's ideas come from it, filtered
    /// and ordered here as the server orders them, so one request refreshes
    /// every tab. When "All" no longer fits one page, it loads the tab's own
    /// first page after it.
    public func loadInitial() async {
        guard !isLoadingInitial, !isLoadingInBackground else { return }
        await loadFirstPage()
    }

    /// The board's load when its screen appears, on opening it and on coming
    /// back to it (from an idea, from "My ideas"): ``loadInitial()``, unless
    /// the board's last successful load is younger than
    /// ``FZBoardFreshness/interval``. Then it sends nothing and changes
    /// nothing, so the board comes back as it was left, its scroll and its
    /// pages included; only the ideas awaiting review are read again from
    /// this device ("My ideas" may have learned that one is public or gone).
    /// Past that minute, a board whose "All" fits one page loads it behind
    /// the ideas on screen, with no spinner.
    ///
    /// On a longer board the minute is the tab's own: that of the last load
    /// of the first page of the status tab and order shown. Past it, the
    /// first page loads behind the ideas on screen and takes its place at the
    /// top of the list, and the pages after it stay, so the list does not
    /// jump; scrolling on asks for the page after the last one loaded.
    func loadUnlessRecent() async {
        refreshNotifications()
        if wholeBoardIDs == nil, savedCopyDate == nil, tabs.entry(for: shownTab) != nil {
            guard !tabs.isRecent(shownTab) else {
                refreshPendingIdeas()
                return
            }
            guard !isLoadingInitial, !isLoadingInBackground else { return }
            await loadFirstPage(inBackground: !ideas.isEmpty, keepingPages: true)
            return
        }
        guard !freshness.isRecent else {
            refreshPendingIdeas()
            return
        }
        guard wholeBoardIDs != nil else {
            await loadInitial()
            return
        }
        guard !isLoadingInitial, !isLoadingInBackground else { return }
        await loadFirstPage(inBackground: true)
    }

    /// The board's pull to refresh: ``loadInitial()``, unless the first page
    /// loaded successfully less than ``FZRefreshCooldown/interval`` ago. Then
    /// it sends nothing and changes nothing, so the ideas stay as they are and
    /// the pull ends at once. A load that failed, of the first page or of a
    /// next one, does not count: the pull after it is sent.
    func refresh() async {
        guard refreshCooldown.allowsRefresh else { return }
        await loadInitial()
    }

    /// Loads again what failed last: the next page when that was the one,
    /// the first otherwise. The "Try again" of the board's failure.
    public func retryLoad() async {
        if failedLoadWasNextPage, hasMore {
            await loadMore()
        } else {
            await loadInitial()
        }
    }

    /// ``loadInitial()`` without its guard: a new status filter or order
    /// starts its own load even while the previous one runs, and the previous
    /// one's pages are then dropped (``generation``). A load that succeeds
    /// then sends again what got no answer before: after the load has ended,
    /// so a write that hangs never holds the board's next pages.
    /// `inBackground`: behind the ideas on screen, with no spinner.
    /// `keepingPages`: on a board that does not fit one page, the first page
    /// takes its place at the top of the tab's ideas and the pages loaded
    /// after it stay (``FZBoardTabCache/refreshFirstPage(_:hasMore:of:)``);
    /// otherwise the tab is that page alone.
    private func loadFirstPage(inBackground: Bool = false, keepingPages: Bool = false) async {
        let takenBefore = unsent.votesTakenSoFar
        guard let loaded = await loadFirstPageAlone(inBackground: inBackground, keepingPages: keepingPages) else { return }
        await resendUnsentWrites(
            using: loaded.client,
            anonymousID: loaded.anonymousID,
            takenBefore: takenBefore,
            inBackground: inBackground,
            keepingPages: keepingPages
        )
    }

    /// The first page and the pages after it while the last loaded idea is
    /// hidden, as ``loadFirstPage(inBackground:)`` loads them, without sending
    /// anything again. Returns the client when the page loaded, `nil`
    /// otherwise.
    ///
    /// On a whole board (``wholeBoardIDs``) the page is "All", whatever tab
    /// is shown, and the tab's ideas come from it; when "All" no longer fits
    /// one page, the tab's own first page loads after it. `takenIn`: the
    /// ideas of the "All" page that loaded before that tab's own page, which
    /// "Notifications" does not ask about again.
    @discardableResult
    private func loadFirstPageAlone(
        inBackground: Bool = false,
        keepingPages: Bool = false,
        takenIn: [String] = []
    ) async -> (client: FeedzzieAPIClient, anonymousID: String)? {
        let loading = generation
        let votesBefore = votesTakenHere
        let askedStatus = wholeBoardIDs == nil ? statusFilter : nil
        if inBackground {
            isLoadingInBackground = true
        } else {
            isLoadingInitial = true
        }
        loadErrorMessage = nil
        defer {
            if loading == generation {
                isLoadingInitial = false
                isLoadingInBackground = false
            }
        }
        let loaded: (client: FeedzzieAPIClient, anonymousID: String)

        do {
            let (client, anonymousID) = try resolveClient()
            let response = try await client.ideas(page: 1, perPage: perPage, status: askedStatus, sort: sort)
            guard loading == generation else { return nil }
            if response.ideas.isEmpty, response.ideasLeftOut > 0 {
                throw FeedzzieError.decoding(message: "None of the \(response.ideasLeftOut) ideas of the first page reads.")
            }
            let more = response.pagination?.hasMore ?? response.hasMore
            let tabsPageFollows = askedStatus != statusFilter && more
            let rows = remember(response.ideas, votesTakenBefore: votesBefore, keepingDrawn: tabsPageFollows)
            ideaUpdatesReader.takeIn(page: response.ideas)
            if askedStatus == nil {
                wholeBoardIDs = more ? nil : rows.map(\.id)
                if !more {
                    // Every tab and order now comes from "All".
                    tabs.removeAll()
                }
                if sort == .top {
                    boardCopy.save(response.ideas, counts: response.counts, fingerprint: client.boardFingerprint)
                }
            }
            if tabsPageFollows {
                // "All" no longer fits one page: the tab's own first page,
                // with a spinner when the tab has no idea to show meanwhile.
                counts = response.counts
                tabs.storeFirstPage(rows.map(\.id), hasMore: more, of: FZBoardTabCache.Key(status: nil, sort: sort))
                return await loadFirstPageAlone(
                    inBackground: inBackground && !ideas.isEmpty,
                    keepingPages: keepingPages,
                    takenIn: rows.map(\.id)
                )
            }
            refreshCooldown.recordSuccess()
            freshness.recordSuccess()
            counts = response.counts
            savedCopyDate = nil
            if askedStatus != statusFilter {
                showWholeBoard()
            } else if wholeBoardIDs != nil {
                ideas = rows
                nextPage = 2
                hasMore = more
            } else {
                let firstIDs = rows.map(\.id)
                showTabEntry(keepingPages
                    ? tabs.refreshFirstPage(firstIDs, hasMore: more, of: shownTab)
                    : tabs.storeFirstPage(firstIDs, hasMore: more, of: shownTab))
            }
            let ids = rows.map(\.id)
            pendingStore.remove(Set(ids))
            refreshPendingIdeas()
            forgetDrawnUnsentVotes(of: Set(ids))
            // Seed the voted + subscribed flags for this page in batch calls.
            // Subscribed seeding runs strictly *after* voted seeding so the
            // two batch round-trips stay ordered (keeps optimistic-flip tests
            // deterministic — nothing races for a later queued response).
            // Only the ideas the board has not asked about yet are sent.
            await seedVotedState(for: ids)
            await seedSubscribedState(for: ids)
            // "Notifications": the followed ideas this load did not list,
            // once a minute at most, then what is new.
            await ideaUpdatesReader.readFollowed(using: client, skipping: ids + takenIn)
            refreshNotifications()
            // Refresh the in-app updates badge (best-effort; no-op without a store).
            await loadPendingUpdates()
            await refreshReviewStatuses(with: client)
            loaded = (client, anonymousID)
        } catch {
            // The ideas on screen stay: a reload that fails says so beside
            // them instead of emptying the board. They are the tab's own,
            // never another tab's.
            guard loading == generation, !Task.isCancelled else { return nil }
            refreshCooldown.recordFailure()
            failedLoadWasNextPage = false
            loadErrorMessage = Self.loadMessage(for: error)
            if Self.isRefusal(error) {
                // A closed board or a revoked key does not keep showing old ideas.
                boardCopy.remove()
                forgetKnownIdeas()
                if savedCopyDate != nil {
                    clearSavedCopyRows()
                }
            } else if Self.getsNoAnswer(error), savedCopyDate != nil || (ideas.isEmpty && knownIdeas.isEmpty) {
                // The saved copy, only while this session has loaded nothing:
                // a tab with no idea known here says why with "Try again".
                showSavedCopy()
            }
            refreshPendingIdeas()
            return nil
        }
        guard loading == generation else { return nil }
        refreshPendingIdeas()
        await loadPagesPastHiddenIdeas()
        guard loading == generation else { return nil }
        return loaded
    }

    /// Appends the next page if more remain, and the pages after it while the
    /// last loaded idea is hidden on this device. No-op while another load is
    /// running.
    public func loadMore() async {
        guard hasMore, !isLoadingMore, !isLoadingInitial, !isLoadingInBackground else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard await loadNextPage() else { return }
        await loadPagesPastHiddenIdeas()
    }

    /// Loads more when the last loaded idea is hidden on this device: a report
    /// or block that hides the last ideas shown leaves the board to fetch the
    /// ones after them. No-op without ideas or more pages.
    func loadMoreIfLastIdeaIsHidden() async {
        guard lastLoadedIdeaIsHidden else { return }
        await loadMore()
    }

    /// Whether the last loaded idea is one this device keeps off the board
    /// (reported, or by a blocked author).
    private var lastLoadedIdeaIsHidden: Bool {
        guard let last = ideas.last else { return false }
        return !moderation.isVisible(last)
    }

    /// Fetches the next pages while more remain and the last loaded idea is
    /// hidden on this device, so a page of ideas the board does not show never
    /// ends it. Stops at the first failure.
    private func loadPagesPastHiddenIdeas() async {
        let loading = generation
        while loading == generation, hasMore, lastLoadedIdeaIsHidden {
            guard await loadNextPage() else { return }
        }
    }

    /// Appends the next page and seeds its flags, and the page after it while
    /// a page adds no idea, some of its ideas not reading, and more remain.
    /// Returns `false` when the request fails, with the failure in
    /// ``loadErrorMessage``, when it is cancelled, with no error, or when the
    /// board was reloaded meanwhile, dropping the page.
    private func loadNextPage() async -> Bool {
        let loading = generation
        let votesBefore = votesTakenHere
        loadErrorMessage = nil
        do {
            let (client, _) = try resolveClient()
            let response = try await client.ideas(page: nextPage, perPage: perPage, status: statusFilter, sort: sort)
            guard loading == generation else { return false }
            if let pageCounts = response.counts { counts = pageCounts }
            // Guard against duplicates if a page is re-requested.
            let listed = Set(ideas.map(\.id))
            let added = remember(response.ideas.filter { !listed.contains($0.id) }, votesTakenBefore: votesBefore)
            ideaUpdatesReader.takeIn(page: response.ideas)
            ideas.append(contentsOf: added)
            nextPage += 1
            hasMore = response.pagination?.hasMore ?? response.hasMore
            if wholeBoardIDs == nil, savedCopyDate == nil {
                tabs.update(shownTab, ids: ideas.map(\.id), hasMore: hasMore, nextPage: nextPage)
            }
            pendingStore.remove(Set(response.ideas.map(\.id)))
            refreshPendingIdeas()
            forgetDrawnUnsentVotes(of: Set(added.map(\.id)))
            // Seed the voted + subscribed flags for the newly loaded page (the
            // seed helpers skip ids we know about, so re-passing is safe).
            await seedVotedState(for: response.ideas.map(\.id))
            await seedSubscribedState(for: response.ideas.map(\.id))
            refreshNotifications()
            // The votes waiting for this page's ideas stay cast.
            drawUnsentVotes()
            if loading == generation, hasMore, added.isEmpty, response.ideasLeftOut > 0 {
                return await loadNextPage()
            }
            return true
        } catch {
            // A failed page load should not wipe the list; just surface it.
            if loading == generation, !Task.isCancelled {
                refreshCooldown.recordFailure()
                failedLoadWasNextPage = true
                loadErrorMessage = Self.loadMessage(for: error)
            }
            return false
        }
    }

    /// Sets the status filter and shows its ideas from page 1, never an
    /// empty board while the board knows ideas in it.
    ///
    /// Passing `nil` clears the filter (shows every status).
    ///
    /// - On a board whose "All" fits one page (its first page said `hasMore`
    ///   false), loaded less than ``FZBoardFreshness/interval`` ago, the
    ///   tab's ideas come from it, filtered and ordered here as the server
    ///   orders them, and nothing is sent. Past that minute they show at once
    ///   and "All" loads again behind them, with no spinner; if it no longer
    ///   fits one page, the tab's own first page loads after it.
    /// - On a longer board, a tab and order shown before comes back as it was
    ///   left, its pages included, in the order the server sent them; one
    ///   whose first page loaded less than ``FZBoardFreshness/interval`` ago
    ///   sends nothing, and scrolling on asks for the page after the last one
    ///   loaded. Past that minute its first page loads behind its ideas and
    ///   takes its place at their top, keeping the pages after it.
    /// - A tab and order shown for the first time on a longer board shows at
    ///   once the ideas the board already knows in that status, in the
    ///   server's order, while its first page loads (`?status=<rawValue>`,
    ///   omitted for `nil`) and then takes their place. With none known,
    ///   ``ideas`` is empty and ``isLoadingInitial`` `true` until it arrives.
    /// - A load that fails keeps the tab's own ideas, never another tab's,
    ///   with ``loadErrorMessage``; with none, the board's failure.
    ///
    /// The votes and follows the board knows are kept: only ideas it has not
    /// seen are asked about. A page of the tab or order before that arrives
    /// late is dropped.
    public func setStatusFilter(_ status: IdeaStatus?) async {
        statusFilter = status
        await showNewTabOrOrder()
    }

    /// Sets the order and shows the ideas in it from page 1, as
    /// ``setStatusFilter(_:)`` does: on a board whose "All" fits one page,
    /// loaded less than a minute ago, they are ordered here as the server
    /// orders them (the most votes or the most recent first, then the
    /// greater id) and nothing is sent. ``IdeaSort/recent`` asks for
    /// `sort=recent`; ``IdeaSort/top`` asks for the server's own order.
    public func setSort(_ sort: IdeaSort) async {
        self.sort = sort
        await showNewTabOrOrder()
    }

    /// The board's status tabs for the last ``counts``: "All" and the
    /// statuses of ``IdeaStatus/flow``.
    var statusTabs: [FZStatusTab] {
        FZStatusTab.tabs(for: visibleCounts)
    }

    /// ``counts`` less the loaded ideas this device keeps off the board
    /// (reported, or by a blocked author), each taken from "All" and from its
    /// own status. The server counts them, so without this a tab reads "Open
    /// (5)" above four rows. An idea hidden but not loaded yet (on a later
    /// page, or under another tab) is still counted: only loaded ideas tell
    /// their status and author. `nil` without ``counts``.
    var visibleCounts: IdeaCounts? {
        guard let counts else { return nil }
        let hidden = ideas.filter { !moderation.isVisible($0) }
        guard !hidden.isEmpty else { return counts }
        var byStatus = counts.byStatus
        for idea in hidden {
            if let n = byStatus[idea.status] { byStatus[idea.status] = max(0, n - 1) }
        }
        return IdeaCounts(all: max(0, counts.all - hidden.count), byStatus: byStatus)
    }

    /// The board's subtitle under its title: how many ideas it has in all
    /// ("12 ideas"), from the server's ``counts``; `nil` without them.
    var ideaCountSubtitle: String? {
        visibleCounts.map { FZStrings.format("feedzzie.list.ideaCount", $0.all) }
    }

    /// Shows the board for a new status filter or order at once, from what it
    /// knows, and loads it when it has to (``setStatusFilter(_:)``). The
    /// load running for the tab or order before is dropped (``generation``).
    private func showNewTabOrOrder() async {
        generation += 1
        isLoadingInitial = false
        isLoadingInBackground = false
        refreshPendingIdeas()
        if savedCopyDate != nil {
            // The saved copy, for this tab and order, until the board loads.
            showSavedCopy()
            await loadFirstPage()
        } else if wholeBoardIDs != nil {
            showWholeBoard()
            drawUnsentVotes()
            guard !freshness.isRecent else { return }
            await loadFirstPage(inBackground: true)
        } else if let entry = tabs.entry(for: shownTab) {
            // A tab and order shown before: as it was left, its pages too.
            showTabEntry(entry)
            drawUnsentVotes()
            if tabs.isRecent(shownTab) {
                // Nothing loads: a failure of the tab before is not this one's.
                loadErrorMessage = nil
                return
            }
            await loadFirstPage(inBackground: !ideas.isEmpty, keepingPages: true)
        } else {
            ideas = Self.locallyOrdered(Array(knownIdeas.values), status: statusFilter, sort: sort)
            nextPage = 1
            hasMore = false
            drawUnsentVotes()
            await loadFirstPage()
        }
    }

    /// The status tab and order shown.
    private var shownTab: FZBoardTabCache.Key {
        FZBoardTabCache.Key(status: statusFilter, sort: sort)
    }

    /// Shows `entry`, what the board knows of the tab and order shown: its
    /// ideas, as the board has them now, in the entry's order, and its next
    /// page. An idea the board now knows in another status leaves the tab,
    /// and its entry.
    private func showTabEntry(_ entry: FZBoardTabCache.Entry) {
        let rows = entry.ids.compactMap { knownIdeas[$0] }.filter { statusFilter == nil || $0.status == statusFilter }
        ideas = rows
        nextPage = entry.nextPage
        hasMore = entry.hasMore
        if rows.count != entry.ids.count {
            tabs.update(shownTab, ids: rows.map(\.id), hasMore: hasMore, nextPage: nextPage)
        }
    }

    /// Shows the tab and order chosen from the whole board
    /// (``wholeBoardIDs``), filtered and ordered here as the server orders
    /// them.
    private func showWholeBoard() {
        guard let ids = wholeBoardIDs else { return }
        ideas = Self.locallyOrdered(ids.compactMap { knownIdeas[$0] }, status: statusFilter, sort: sort)
        nextPage = 2
        hasMore = false
    }

    /// Keeps `rows`, ideas the server just sent, in ``knownIdeas`` and
    /// returns them as the board shows them: a row whose vote is on its way,
    /// or was taken by the server after the page was asked for (when
    /// ``votesTakenHere`` was `votesTakenBefore`), keeps the count that vote
    /// drew, which the page may not count. `keepingDrawn`: a page the board
    /// does not show, which asks for no flag; an idea whose vote waiting to
    /// be sent is drawn keeps the board's own version, its drawn count with
    /// its flag, until a page the board shows brings it.
    private func remember(_ rows: [Idea], votesTakenBefore: Int, keepingDrawn: Bool = false) -> [Idea] {
        rows.map { row in
            if keepingDrawn, drawnUnsentVotes.contains(row.id), let kept = knownIdea(row.id) {
                knownIdeas[row.id] = kept
                return kept
            }
            var shown = row
            let votedSinceAsked = votesInFlight.contains(row.id)
                || lastVoteTakenHere[row.id, default: 0] > votesTakenBefore
            if votedSinceAsked, let drawn = knownIdea(row.id) {
                shown = Self.withVoteCount(row, drawn.voteCount)
            }
            knownIdeas[row.id] = shown
            return shown
        }
    }

    /// The idea `id` as the board has it: its row, or the idea it knows from
    /// another tab or order.
    private func knownIdea(_ id: String) -> Idea? {
        ideas.first { $0.id == id } ?? knownIdeas[id]
    }

    /// Forgets every idea this session knows, for a board the server refused:
    /// a new tab or order loads it again.
    private func forgetKnownIdeas() {
        knownIdeas = [:]
        wholeBoardIDs = nil
        tabs.removeAll()
    }

    // MARK: - A single idea

    /// Turns this into a board of `idea` alone: the votes of an idea's detail
    /// opened on its own (a deep link, the roadmap), which vote on it as the
    /// board does. Loads nothing.
    func showOnly(_ idea: Idea) {
        ideas = [idea]
        nextPage = 2
        hasMore = false
    }

    /// Asks whether the user voted on the ideas shown, in one batch, as a page
    /// load does.
    func seedVotes() async {
        await seedVotedState(for: ideas.map(\.id))
    }

    /// Whether `idea` is near the end of the list and should trigger a page load.
    public func shouldLoadMore(after idea: Idea) -> Bool {
        guard hasMore, let index = ideas.firstIndex(of: idea) else { return false }
        // Trigger when within the last 5 rows.
        return index >= ideas.count - 5
    }

    // MARK: - Voted state seeding

    /// Seeds the voted flags for `ideaIDs` in a single `POST /api/widget/votes/batch`
    /// call. Used by ``loadInitial()`` / ``loadMore()`` after a page loads so the
    /// list no longer fans out one `GET /votes` per visible row (429 risk).
    ///
    /// Two guards keep it correct and cheap (mirroring the single-idea helper):
    ///   • **Request-time:** only ids we haven't already requested *and* don't
    ///     already have a flag for are put in the batch — so an id flipped
    ///     optimistically before the seed runs is never re-probed.
    ///   • **Apply-time:** each returned flag is written only when
    ///     `votedByIdeaID[id] == nil`, so a vote the user cast *while the batch
    ///     was in flight* is never clobbered by a stale seed value.
    ///
    /// Best-effort: on failure the ids are un-marked (so a later load can retry)
    /// and no error is surfaced — the 409/404 reconciliation in ``toggleVote(_:)``
    /// remains the safety net for an unknown flag.
    private func seedVotedState(for ideaIDs: [String]) async {
        let pending = ideaIDs.filter {
            !votedStateRequested.contains($0) && votedByIdeaID[$0] == nil
        }
        guard !pending.isEmpty else { return }
        pending.forEach { votedStateRequested.insert($0) }

        do {
            let (client, anonID) = try resolveClient()
            let votes = try await client.hasVotedBatch(ideaIds: pending, anonymousId: anonID)
            for (id, voted) in votes where votedByIdeaID[id] == nil {
                votedByIdeaID[id] = voted
            }
            // A vote the server has, cast before this version or anywhere
            // else, is followed from the status the board shows, with no
            // news: the start its next change is compared with.
            for (id, voted) in votes.sorted(by: { $0.key < $1.key }) where voted && votedByIdeaID[id] == true {
                ideaUpdatesReader.follow(vote: id, status: knownIdea(id)?.status)
            }
        } catch {
            // Swallow: leave the flags unknown and allow a later retry.
            pending.forEach { votedStateRequested.remove($0) }
        }
    }

    /// Seeds the subscribed flags for `ideaIDs` in a single
    /// `POST /api/widget/subscriptions/batch` call — the exact mirror of
    /// ``seedVotedState(for:)`` (request-time + apply-time guards, best-effort
    /// error swallowing). Populates ``subscribedByIdeaID`` so the list knows,
    /// e.g., whether an ``FeedzzieConfig/autoSubscribeOnVote`` subscribe is
    /// already redundant.
    private func seedSubscribedState(for ideaIDs: [String]) async {
        guard Feedzzie.isClosedLoopEnabled else { return }
        let pending = ideaIDs.filter {
            !subscribedStateRequested.contains($0) && subscribedByIdeaID[$0] == nil
        }
        guard !pending.isEmpty else { return }
        pending.forEach { subscribedStateRequested.insert($0) }

        do {
            let (client, anonID) = try resolveClient()
            let subs = try await client.subscribedBatch(ideaIds: pending, anonymousId: anonID)
            for (id, subscribed) in subs where subscribedByIdeaID[id] == nil {
                subscribedByIdeaID[id] = subscribed
            }
        } catch {
            // Swallow: leave the flags unknown and allow a later retry.
            pending.forEach { subscribedStateRequested.remove($0) }
        }
    }

    /// On-demand seed of the voted flag for a single `idea` via `GET /votes`.
    ///
    /// > Important: This is **not** called per visible row anymore — doing so
    /// > fanned out one request per row and risked 429s. It is kept as an
    /// > internal, single-idea helper for callers that genuinely need the flag
    /// > up front (e.g. a detail screen). The list seeds voted state in bulk via
    /// > ``seedVotedState(for:)`` and relies on optimistic voting + 409/404
    /// > reconciliation in ``toggleVote(_:)`` instead.
    ///
    /// Fetches at most once per idea; failures are swallowed (a missing flag
    /// defaults to "not voted" in the UI).
    internal func loadVotedState(for idea: Idea) async {
        guard !votedStateRequested.contains(idea.id) else { return }
        votedStateRequested.insert(idea.id)

        do {
            let (client, anonID) = try resolveClient()
            let voted = try await client.hasVoted(
                ideaId: idea.id,
                anonymousId: anonID
            )
            // Don't clobber an optimistic flip that happened while in flight.
            if votedByIdeaID[idea.id] == nil {
                votedByIdeaID[idea.id] = voted
            }
        } catch {
            // Best-effort: allow a retry on next appear.
            votedStateRequested.remove(idea.id)
        }
    }

    /// Convenience accessor for the voted flag of an idea (default `false`).
    public func hasVoted(_ idea: Idea) -> Bool {
        votedByIdeaID[idea.id] ?? false
    }

    /// The vote count of `idea` as the board knows it: its row's, or that of
    /// the idea the board knows from another tab or order, or, for an idea
    /// voted on here that the board neither lists nor knows, the count that
    /// vote left; otherwise `idea`'s own.
    func voteCount(of idea: Idea) -> Int {
        knownIdea(idea.id)?.voteCount
            ?? unlistedVoteCounts[idea.id]
            ?? idea.voteCount
    }

    /// Puts `count` on the row of `idea` and on the idea the board knows, so
    /// every tab and order shows it; or keeps it apart when the board neither
    /// lists nor knows it.
    private func setVoteCount(_ count: Int, of idea: Idea) {
        var kept = false
        if let index = ideas.firstIndex(where: { $0.id == idea.id }) {
            ideas[index] = Self.withVoteCount(ideas[index], count)
            kept = true
        }
        if let known = knownIdeas[idea.id] {
            knownIdeas[idea.id] = Self.withVoteCount(known, count)
            kept = true
        }
        if !kept {
            unlistedVoteCounts[idea.id] = max(0, count)
        }
    }

    /// Convenience accessor for the subscribed flag of an idea (default `false`).
    func isSubscribed(_ idea: Idea) -> Bool {
        subscribedByIdeaID[idea.id] ?? false
    }

    /// Records that the user follows `idea` or not, as an idea's detail
    /// subscribed or unsubscribed it with its bell.
    func recordSubscribed(_ subscribed: Bool, for idea: Idea) {
        subscribedByIdeaID[idea.id] = subscribed
    }

    // MARK: - In-app updates badge

    /// Refreshes ``pendingUpdatesCount``: the count of ideas the user followed
    /// that have since shipped and not yet been seen.
    ///
    /// Best-effort — swallows any error (a failed changelog fetch just leaves the
    /// last count). It **no-ops without a resolvable store** (no runtime, no
    /// injected store), so it never issues a changelog request when the SDK isn't
    /// configured. Called from ``loadInitial()`` and after ``markUpdatesSeen()``.
    /// Also a no-op (count stays `0`, no changelog request) while
    /// ``FeedzzieConfig/closedLoop`` is ``FeedzzieConfig/Visibility/hide``.
    func loadPendingUpdates() async {
        guard Feedzzie.isClosedLoopEnabled else {
            pendingUpdateIDs = []
            pendingUpdatesCount = 0
            return
        }
        guard let store = resolveStore() else { return }
        do {
            let (client, _) = try resolveClient()
            let response = try await client.changelog()
            let pending = Feedzzie.pending(in: response.entries, store: store)
            pendingUpdateIDs = pending.map(\.id)
            pendingUpdatesCount = pending.count
        } catch {
            // Best-effort: keep the previous count.
        }
    }

    /// Whether the board should render the updates bell: the closed loop is on
    /// and there is at least one pending update.
    var showsUpdatesBell: Bool {
        Feedzzie.isClosedLoopEnabled && pendingUpdatesCount > 0
    }

    /// Marks the currently-counted updates as seen and clears the badge.
    ///
    /// Deterministic and synchronous: it records the ids cached by the last
    /// ``loadPendingUpdates()`` via the local store and zeroes the count — no
    /// re-fetch, so the badge clears instantly with no race. Persisted, so the
    /// same ships don't reappear on the next ``loadPendingUpdates()``.
    func markUpdatesSeen() {
        resolveStore()?.markSeenShipped(pendingUpdateIDs)
        pendingUpdateIDs = []
        pendingUpdatesCount = 0
    }

    // MARK: - Notifications

    /// How many of ``notifications`` are unread: the bell's badge.
    var unreadNotificationsCount: Int {
        notifications.filter { !$0.isRead }.count
    }

    /// Whether the bar shows the bell (``FeedzzieConfig/ideaUpdates``).
    var showsNotificationsBell: Bool {
        ideaUpdatesReader.isEnabled
    }

    /// Takes into ``notifications`` what the device has now. Sends nothing.
    private func refreshNotifications() {
        let next = ideaUpdatesReader.notifications
        if next != notifications {
            notifications = next
        }
    }

    /// ``notifications`` as the device now has them read or unread, with no
    /// new one: only opening the board and a real load bring those.
    private func refreshReadState() {
        let current = Dictionary(ideaUpdatesReader.notifications.map { ($0.id, $0) }) { first, _ in first }
        let next = notifications.compactMap { current[$0.id] }
        if next != notifications {
            notifications = next
        }
    }

    /// The idea `notification` opens: the board's row of it, or the last one
    /// read of it, or `nil` while this session has not read it.
    func idea(for notification: FZIdeaNotification) -> Idea? {
        idea(id: notification.ideaID)
    }

    /// The idea `id` as the board knows it, or as the last read of it listed
    /// it.
    func idea(id: String) -> Idea? {
        knownIdea(id) ?? ideaUpdatesReader.row(of: id)
    }

    /// Marks `notification` read: the user tapped it or swiped it as read.
    func markNotificationRead(_ notification: FZIdeaNotification) {
        ideaUpdatesReader.markRead([notification.id])
        refreshReadState()
    }

    /// Marks `notification` unread again, from its swipe action.
    func markNotificationUnread(_ notification: FZIdeaNotification) {
        ideaUpdatesReader.markUnread([notification.id])
        refreshReadState()
    }

    /// Blocks whoever sent `idea` ("Block author"): their ideas stop showing,
    /// and their notifications are forgotten at once, those of the ideas the
    /// board knows included.
    func blockAuthor(of idea: Idea) {
        moderation.blockAuthor(of: idea)
        ideaUpdatesReader.forgetNotifications(ofAuthorOf: idea, among: ideas + Array(knownIdeas.values))
        refreshReadState()
    }

    /// "Mark all as read": every notification of ``notifications``.
    func markAllNotificationsRead() {
        ideaUpdatesReader.markRead(Set(notifications.filter { !$0.isRead }.map(\.id)))
        refreshReadState()
    }

    /// Follows `idea`, voted on here, from the status the board shows, or
    /// stops following it when the vote was taken back.
    private func followVote(_ voted: Bool, on idea: Idea) {
        if voted {
            ideaUpdatesReader.follow(vote: idea.id, status: knownIdea(idea.id)?.status ?? idea.status)
        } else {
            ideaUpdatesReader.unfollowVote(idea.id)
        }
    }

    // MARK: - Submitting

    /// Submits a new idea, honouring ``FeedzzieConfig/emailField``.
    ///
    /// When `emailField == .required` and no email is supplied, this fails
    /// locally (without a round-trip). The backend's own 400 is surfaced too:
    /// a board with `require_email` on refuses an idea sent without an email,
    /// and ``errorMessage`` then says, in the user's language, that one is
    /// required, while the log tells the developer to set `emailField`.
    ///
    /// On a board whose `/config` has `require_description` on, an idea whose
    /// description has fewer than 20 characters fails locally too
    /// (``BoardDescriptionRequirement``). The server's own refusal of a short
    /// or missing description (a board that turned the setting on after
    /// `/config` answered) says the same in the user's language, never the
    /// server's English. A 429, the board's daily limit of ideas, its hourly
    /// limit per network or its anti-fraud check, says that no more ideas can
    /// be sent for now and, from its `Retry-After`, about when to try again
    /// ("in about 5 hours").
    ///
    /// An idea that gets no answer (the connection failed, or a 5xx), or a 409
    /// (the server is still writing an earlier request for it), is not a
    /// failure: it waits on this device and is sent again later, with the
    /// same `Idempotency-Key`, so a server that honours it stores it once
    /// (``UnsentWritesStore``). This returns `nil` then, with no
    /// ``errorMessage``, and ``pendingNotice`` says it will be sent: it being
    /// set is the sign that the idea was saved. "My ideas" shows it as
    /// waiting to send. Called again with the same title and description
    /// while it waits, it sends it with that key, so it is never stored twice.
    ///
    /// A call made while another submission is running (``isSubmitting``)
    /// returns `nil` and sends nothing, setting neither ``errorMessage`` nor
    /// ``pendingNotice``: a form of your own disables Submit while
    /// ``isSubmitting``.
    ///
    /// - Returns: the created ``Idea`` on success; `nil` with ``errorMessage``
    ///   set when it was refused; `nil` with ``pendingNotice`` set and no
    ///   ``errorMessage`` when it waits to be sent; `nil` with neither when
    ///   another submission is running, which sends nothing.
    @discardableResult
    public func submitIdea(
        title: String,
        description: String?,
        email: String?
    ) async -> Idea? {
        await submitIdea(title: title, description: description, email: email, acceptingRulesVersion: nil)
    }

    /// Submits a new idea as ``submitIdea(title:description:email:)`` does and,
    /// once it is sent, records that the user agreed to the board rules of
    /// `rulesVersion` (the new-idea form passes it while it asks for them). A
    /// failed submission records nothing, so the form asks again.
    @discardableResult
    func submitIdea(
        title: String,
        description: String?,
        email: String?,
        acceptingRulesVersion rulesVersion: Int?
    ) async -> Idea? {
        let outcome = await submitIdea(
            title: title,
            description: description,
            email: email,
            acceptingRulesVersion: rulesVersion,
            idempotencyKey: nil
        )
        guard case .sent(let idea) = outcome else { return nil }
        return idea
    }

    /// How sending an idea from the form ended.
    enum SubmitOutcome: Equatable {
        /// The server created it.
        case sent(Idea)
        /// It got no answer, or a 409, and waits on this device to be sent
        /// again.
        case savedToSend
        /// It was not sent: ``errorMessage`` says why.
        case failed
    }

    /// Submits a new idea as ``submitIdea(title:description:email:acceptingRulesVersion:)``
    /// does, with `idempotencyKey`: the new-idea form passes one per draft,
    /// the same on every attempt, so a server that honours it never stores
    /// the draft twice. With `nil`, it is the key of the same idea waiting to
    /// be sent to this board, or a new one. An idea that gets no answer, or a
    /// 409, waits on this device, with that key, to be sent again
    /// (``SubmitOutcome/savedToSend``), and the agreement to the rules is
    /// recorded then.
    @discardableResult
    func submitIdea(
        title: String,
        description: String?,
        email: String?,
        acceptingRulesVersion rulesVersion: Int?,
        idempotencyKey: String?
    ) async -> SubmitOutcome {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            errorMessage = FZStrings.string("feedzzie.error.titleRequired")
            return .failed
        }

        let trimmedEmail = email?.trimmingCharacters(in: .whitespacesAndNewlines)
        let emailValue = (trimmedEmail?.isEmpty ?? true) ? nil : trimmedEmail
        if Feedzzie.config.emailField == .required, emailValue == nil {
            errorMessage = FZStrings.string("feedzzie.error.emailRequired")
            return .failed
        }

        if descriptionRequirement.isRequired, !BoardDescriptionRequirement.isLongEnough(description ?? "") {
            errorMessage = Self.descriptionTooShortMessage
            return .failed
        }

        guard !isSubmitting else { return .failed }
        isSubmitting = true
        errorMessage = nil
        pendingNotice = nil
        defer { isSubmitting = false }

        let trimmedDescription = description?.trimmingCharacters(in: .whitespacesAndNewlines)
        let descriptionValue = (trimmedDescription?.isEmpty ?? true) ? nil : trimmedDescription
        let fingerprint = (try? resolveClient())?.client.boardFingerprint
        let key = idempotencyKey
            ?? unsent.keyOfIdeaWaiting(title: trimmedTitle, description: descriptionValue, to: fingerprint)
            ?? UUID().uuidString

        do {
            let (client, anonID) = try resolveClient()
            let posted = try await client.postIdea(
                title: trimmedTitle,
                description: descriptionValue,
                anonymousId: anonID,
                email: emailValue,
                idempotencyKey: key
            )
            ideaRecords.record(posted)
            unsent.removeIdea(key: key)
            if let rulesVersion {
                moderation.acceptRules(version: rulesVersion)
            }
            if posted.pending == true {
                pendingNotice = FZStrings.string("feedzzie.ideas.pending")
            }
            show(posted)
            Feedzzie.emit(.ideaSubmitted(ideaID: posted.idea.id))
            return .sent(posted.idea)
        } catch let error as FeedzzieError where error.keepsIdeaToSendAgain && !Task.isCancelled {
            // It may or may not have arrived: it waits here, with its key, and
            // is sent again later; the server stores it once.
            unsent.saveIdea(
                key: key,
                title: trimmedTitle,
                description: descriptionValue,
                email: emailValue,
                fingerprint: fingerprint
            )
            if let rulesVersion {
                moderation.acceptRules(version: rulesVersion)
            }
            pendingNotice = FZStrings.string("feedzzie.ideas.unsent")
            return .savedToSend
        } catch {
            errorMessage = submitMessage(for: error, emailSent: emailValue != nil)
            return .failed
        }
    }

    /// The records an idea sent from this board goes into.
    private var ideaRecords: FZIdeaRecords {
        FZIdeaRecords(moderation: moderation, sent: sentStore, pending: pendingStore, updates: ideaUpdatesReader)
    }

    /// Shows `posted`, an idea the server just created: in "In review" on
    /// this device while it awaits review, at the top of the board when it is
    /// public (unless another status tab is open), counted in its tabs, and
    /// known to every tab and order the board shows after.
    private func show(_ posted: PostedIdea) {
        let idea = posted.idea
        if posted.pending == true {
            // Awaiting review: not in the approved list, so it shows in
            // "In review" on this device until it is.
            refreshPendingIdeas()
        } else if knownIdeas[idea.id] == nil, !ideas.contains(where: { $0.id == idea.id }) {
            // Public, or a server that sends no `pending`: prepend it so
            // the user sees immediate feedback, unless another status tab
            // is open, and count it in its tabs.
            knownIdeas[idea.id] = idea
            wholeBoardIDs?.append(idea.id)
            tabs.insertFirst(idea.id, status: idea.status)
            if statusFilter == nil || statusFilter == idea.status {
                ideas.insert(idea, at: 0)
            }
            counts = counts?.adding(idea.status)
        }
    }

    // MARK: - Ideas awaiting review

    /// Asks the server how the review of the most recent ideas awaiting review
    /// stands (at most 20, the server's limit) and forgets the approved ones,
    /// which the board lists, and the gone ones (rejected, deleted or private).
    /// Best-effort: a failure changes nothing and shows no error. No request
    /// without ideas awaiting review, or while a status filter hides them.
    private func refreshReviewStatuses(with client: FeedzzieAPIClient) async {
        guard statusFilter == nil else { return }
        let ids = pendingStore.active().prefix(20).map(\.id)
        guard let statuses = try? await client.reviewStatus(ideaIds: ids) else { return }
        pendingStore.remove(Set(statuses.filter { $0.value != .pending }.keys))
    }

    /// Publishes the ideas awaiting review: none while a status filter is on.
    private func refreshPendingIdeas() {
        pendingIdeas = statusFilter == nil ? pendingStore.active() : []
    }

    // MARK: - Voting (optimistic)

    /// Toggles the vote on `idea` optimistically: it flips the local voted flag
    /// and adjusts the vote count immediately, then calls the network.
    ///
    /// Reconciliation against the server (instead of pre-probing each row):
    ///   • vote → **409 (already voted)**: treated as success — the flag stays
    ///     `true`, but the optimistic `+1` is reverted (the list count already
    ///     included this user's vote); no error is surfaced.
    ///   • unvote → **404 (no vote existed)**: treated as success — the flag
    ///     stays `false`, the optimistic `−1` is reverted; no error.
    ///   • **no answer** (the connection failed, a cancelled request aside, or
    ///     a 5xx): the flip stays, with no alert, and the vote waits on this
    ///     device to be sent again later (``UnsentWritesStore``); the event
    ///     comes once the server confirms it.
    ///   • any other failure rolls back fully and sets ``errorMessage``.
    ///
    /// Unvoting is only attempted when ``FeedzzieConfig/allowUndoVote`` is `true`.
    ///
    /// An idea the board does not list (a detail whose row a reload took away)
    /// is voted on all the same: its count is kept apart, in
    /// ``voteCount(of:)``, and no row is added.
    public func toggleVote(_ idea: Idea) async {
        let isVoted = hasVoted(idea)

        // If already voted but undo is disabled, do nothing.
        if isVoted, !Feedzzie.config.allowUndoVote { return }

        // A vote still waiting to be sent is drawn here but may not be on the
        // server: whatever the server answers now, the count drawn is right.
        let waitedToBeSent = unsent.vote(for: idea.id) != nil
        let newVoted = !isVoted
        switch await sendVote(newVoted, on: idea, countAgrees: waitedToBeSent) {
        case .agreed:
            unsent.removeVote(ideaID: idea.id)
        case .noAnswer:
            unsent.saveVote(ideaID: idea.id, voted: newVoted)
        case .rateLimited, .refused:
            break
        }
    }

    /// How a vote sent from the board ended.
    private enum VoteSent {
        /// The server has it or agrees with it.
        case agreed
        /// It may or may not have arrived: the flip stays.
        case noAnswer
        /// 429: rolled back.
        case rateLimited
        /// Any other failure: rolled back.
        case refused
    }

    /// Sets the vote on `idea` to `newVoted` optimistically and sends it, as
    /// a tap does: reconciled on a 409 or 404, kept drawn with no answer,
    /// rolled back on anything else, with an alert when `alerts`.
    /// `countAgrees`: the count drawn already stands for the server's
    /// agreeing answer, so a 409 or 404 keeps it.
    /// `alreadyDrawn`: the row already shows `newVoted`, drawn for a vote
    /// waiting to be sent, so it is sent without another flip.
    private func sendVote(
        _ newVoted: Bool,
        on idea: Idea,
        countAgrees: Bool,
        alerts: Bool = true,
        alreadyDrawn: Bool = false
    ) async -> VoteSent {
        let step = newVoted ? 1 : -1
        let previousCount = voteCount(of: idea) - (alreadyDrawn ? step : 0)
        let previousVoted = alreadyDrawn ? !newVoted : votedByIdeaID[idea.id]

        // Optimistic flip.
        if !alreadyDrawn {
            votedByIdeaID[idea.id] = newVoted
            setVoteCount(previousCount + step, of: idea)
        }
        votesInFlight.insert(idea.id)
        defer { votesInFlight.remove(idea.id) }

        do {
            let (client, anonID) = try resolveClient()
            if newVoted {
                _ = try await client.vote(
                    ideaId: idea.id,
                    anonymousId: anonID,
                    email: nil
                )
            } else {
                try await client.unvote(
                    ideaId: idea.id,
                    anonymousId: anonID
                )
            }
            votesTakenHere += 1
            lastVoteTakenHere[idea.id] = votesTakenHere
            Feedzzie.emit(newVoted ? .voted(ideaID: idea.id) : .unvoted(ideaID: idea.id))
            drawnUnsentVotes.remove(idea.id)
            followVote(newVoted, on: idea)
            if newVoted { await autoSubscribeAfterVote(idea.id) }
            return .agreed
        } catch let error as FeedzzieError where Self.isReconcilable(error, newVoted: newVoted) {
            // The server's state already matches the flag we optimistically set,
            // so the flip is correct — but the list's `vote_count` already
            // reflected this user's vote, so our optimistic ±1 double-counted.
            // Keep `newVoted`, revert the count to the original list value, and
            // do NOT surface an error.
            //   • vote → 409 (already voted): voted stays true, drop the +1.
            //   • unvote → 404 (no vote existed): voted stays false, drop the −1.
            if !countAgrees {
                setVoteCount(previousCount, of: idea)
            }
            // The server already agrees with the flag, so this counts as success.
            Feedzzie.emit(newVoted ? .voted(ideaID: idea.id) : .unvoted(ideaID: idea.id))
            drawnUnsentVotes.remove(idea.id)
            followVote(newVoted, on: idea)
            if newVoted { await autoSubscribeAfterVote(idea.id) }
            return .agreed
        } catch let error as FeedzzieError where error.isNoAnswer && !Task.isCancelled {
            // It may or may not have arrived: the flip stays, with no alert,
            // and the vote is sent again later.
            drawnUnsentVotes.insert(idea.id)
            followVote(newVoted, on: idea)
            return .noAnswer
        } catch {
            // Any other error: roll back fully to the pre-flip state.
            setVoteCount(previousCount, of: idea)
            votedByIdeaID[idea.id] = previousVoted
            drawnUnsentVotes.remove(idea.id)
            if alerts {
                errorMessage = Self.message(for: error)
            }
            if case .rateLimited? = error as? FeedzzieError {
                return .rateLimited
            }
            return .refused
        }
    }

    /// Best-effort auto-subscribe after a successful up-vote, gated on
    /// ``FeedzzieConfig/autoSubscribeOnVote``. Fires `POST /ideas/{id}/subscribe`,
    /// records the subscribed flag, and emits
    /// ``Feedzzie/ClosedLoopEvent/subscribed(ideaID:)`` to
    /// ``Feedzzie/onClosedLoopEvent``.
    /// A no-op when the flag is off or the idea is already known-subscribed.
    /// Never surfaces an error — the vote already succeeded.
    private func autoSubscribeAfterVote(_ ideaID: String) async {
        guard Feedzzie.isClosedLoopEnabled, Feedzzie.config.autoSubscribeOnVote else { return }
        guard subscribedByIdeaID[ideaID] != true else { return }
        guard let resolved = try? resolveClient() else { return }
        do {
            _ = try await resolved.client.subscribe(ideaId: ideaID, anonymousId: resolved.anonymousID)
            subscribedByIdeaID[ideaID] = true
            Feedzzie.emit(.subscribed(ideaID: ideaID))
        } catch {
            // Best-effort: swallow (voting already succeeded).
        }
    }

    /// Whether a failed vote/unvote is actually a benign "server already agrees"
    /// case that should be reconciled (count reverted) rather than rolled back:
    /// a 409 on a vote (already voted) or a 404 on an unvote (no vote existed).
    private static func isReconcilable(_ error: FeedzzieError, newVoted: Bool) -> Bool {
        switch error {
        case .conflict where newVoted: return true   // vote → already voted
        case .notFound where !newVoted: return true  // unvote → no vote existed
        default: return false
        }
    }

    // MARK: - The saved copy

    /// Shows the board's saved copy, filtered and ordered here for the status
    /// tab and order chosen, with its tabs' numbers and the votes waiting to
    /// be sent drawn on it. With no copy (none, expired, of another board),
    /// the board shows its failure.
    private func showSavedCopy() {
        guard let resolved = try? resolveClient(),
              let copy = boardCopy.copy(for: resolved.client.boardFingerprint)
        else {
            if savedCopyDate != nil { clearSavedCopyRows() }
            return
        }
        ideas = Self.locallyOrdered(copy.ideas.map(\.idea), status: statusFilter, sort: sort)
        counts = copy.counts
        nextPage = 2
        hasMore = false
        savedCopyDate = copy.savedAt
        // The copy keeps no votes of the person: its rows start from its own
        // counts, and only the votes waiting are drawn on them, again after a
        // "Try again" that fails too.
        votedByIdeaID = [:]
        votedStateRequested = []
        drawnUnsentVotes = []
        drawUnsentVotes()
    }

    /// Takes the saved copy's rows off the board.
    private func clearSavedCopyRows() {
        ideas = []
        counts = nil
        hasMore = false
        savedCopyDate = nil
        votedByIdeaID = [:]
        votedStateRequested = []
        drawnUnsentVotes = []
    }

    /// `ideas` in `status` (all of them for `nil`), ordered as the server
    /// orders `sort`: the most voted first, then the greater id; or the most
    /// recent first, then the greater id.
    static func locallyOrdered(_ ideas: [Idea], status: IdeaStatus?, sort: IdeaSort) -> [Idea] {
        let shown = status.map { status in ideas.filter { $0.status == status } } ?? ideas
        return shown.sorted { a, b in
            switch sort {
            case .top:
                if a.voteCount != b.voteCount { return a.voteCount > b.voteCount }
            case .recent:
                if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
            }
            return a.id > b.id
        }
    }

    // MARK: - Writes sent again

    /// Sends again the votes and ideas that got no answer before, through the
    /// shared re-send (``UnsentWritesStore/resend(using:anonymousID:records:board:)``),
    /// the votes of this page through its rows; then draws on the page the
    /// votes still waiting.
    /// `takenBefore`: ``UnsentWritesStore/votesTakenSoFar`` before the page
    /// was asked for.
    /// `inBackground`: the page loaded behind the ideas on screen, and so
    /// does the page read again here.
    /// `keepingPages`: the page read again keeps the tab's pages after it, as
    /// the page did.
    private func resendUnsentWrites(
        using client: FeedzzieAPIClient,
        anonymousID: String,
        takenBefore: Int,
        inBackground: Bool,
        keepingPages: Bool
    ) async {
        settleVotesTheServerHas()
        await unsent.resend(using: client, anonymousID: anonymousID, records: ideaRecords, board: self)
        // A re-send this board did not drive (the one `/config` started) gave
        // the server votes of ideas this board knows, maybe after the page was
        // asked for. The page read again brings "All" on a whole board, the
        // tab's ideas otherwise: their counts and flags are read again, once;
        // the others keep theirs until a page that brings them asks again.
        let knownTaken = unsent.votesTakenOutsideBoard(after: takenBefore).filter { knownIdea($0) != nil }
        let readAgain = wholeBoardIDs != nil ? knownTaken : knownTaken.intersection(ideas.map(\.id))
        drawnUnsentVotes.formUnion(knownTaken.subtracting(readAgain))
        if !readAgain.isEmpty {
            for id in readAgain {
                votedByIdeaID[id] = nil
                votedStateRequested.remove(id)
            }
            await loadFirstPageAlone(inBackground: inBackground, keepingPages: keepingPages)
        }
        drawUnsentVotes()
    }

    /// Forgets the votes waiting that the page's flags, told by the server,
    /// show it already has: a request that got no answer had arrived. The
    /// copy saved from this page counts them already, so they must not be
    /// drawn on it again.
    private func settleVotesTheServerHas() {
        for idea in ideas where !drawnUnsentVotes.contains(idea.id) && !votesInFlight.contains(idea.id) {
            guard let waiting = unsent.vote(for: idea.id), votedByIdeaID[idea.id] == waiting.voted else { continue }
            unsent.removeVote(ideaID: idea.id)
            Feedzzie.emit(waiting.voted ? .voted(ideaID: idea.id) : .unvoted(ideaID: idea.id))
        }
    }

    /// Draws on the rows the votes waiting to be sent that they do not show
    /// yet: the person cast them, so they stay cast.
    private func drawUnsentVotes() {
        for idea in ideas {
            guard let waiting = unsent.vote(for: idea.id), votedByIdeaID[idea.id] != waiting.voted else { continue }
            votedByIdeaID[idea.id] = waiting.voted
            setVoteCount(voteCount(of: idea) + (waiting.voted ? 1 : -1), of: idea)
            drawnUnsentVotes.insert(idea.id)
        }
    }

    /// Forgets the flags drawn for votes waiting to be sent on the ideas
    /// `ids` of the page that just loaded, so it asks the server for them:
    /// their counts are the server's. Ideas the page does not bring keep
    /// theirs, drawn with their counts, and so do ideas whose vote is on its
    /// way, which keep the count it drew.
    private func forgetDrawnUnsentVotes(of ids: Set<String>) {
        let forgotten = drawnUnsentVotes.intersection(ids).subtracting(votesInFlight)
        for id in forgotten {
            votedByIdeaID[id] = nil
            votedStateRequested.remove(id)
        }
        drawnUnsentVotes.subtract(forgotten)
    }

    /// Whether a failed load of the ideas got no answer the board can use: no
    /// connection (a cancelled request aside), a timeout, a 5xx, a 429, or a
    /// response that does not read (the ideas each read on their own, so only
    /// a page of another shape, or a first page none of whose ideas reads,
    /// gets here).
    private static func getsNoAnswer(_ error: Error) -> Bool {
        switch error as? FeedzzieError {
        case .network?, .server?, .rateLimited?, .decoding?: true
        default: false
        }
    }

    /// Whether the server refused the board: a revoked or wrong key (401), a
    /// board turned off or not allowed for this app (403), or none (404).
    private static func isRefusal(_ error: Error) -> Bool {
        switch error as? FeedzzieError {
        case .unauthorized?, .forbidden?, .notFound?: true
        default: false
        }
    }

    // MARK: - Helpers

    /// Returns a copy of `idea` with a clamped vote count (never below zero),
    /// carrying every other field through — including the closed-loop
    /// `subscribed` / `shippedAt` / `releaseNote` and the `authorRef` so an
    /// optimistic vote never drops them.
    private static func withVoteCount(_ idea: Idea, _ count: Int) -> Idea {
        Idea(
            id: idea.id,
            title: idea.title,
            description: idea.description,
            status: idea.status,
            voteCount: max(0, count),
            commentCount: idea.commentCount,
            createdAt: idea.createdAt,
            topic: idea.topic,
            subscribed: idea.subscribed,
            shippedAt: idea.shippedAt,
            releaseNote: idea.releaseNote,
            authorRef: idea.authorRef
        )
    }

    /// Maps any error into a user-facing string.
    private static func message(for error: Error) -> String {
        if let feedzzie = error as? FeedzzieError {
            return feedzzie.errorDescription ?? FZStrings.string("feedzzie.error.generic")
        }
        if let config = error as? Feedzzie.ConfigurationError {
            return config.errorDescription ?? FZStrings.string("feedzzie.error.notConfigured")
        }
        return (error as NSError).localizedDescription
    }

    /// Writes `message` to the console: the unified log, subsystem
    /// `com.feedzzie.sdk`. It carries no data of the user.
    private nonisolated static func logToConsole(_ message: String) {
        Logger(subsystem: "com.feedzzie.sdk", category: "board").error("\(message, privacy: .public)")
    }

    /// Why an idea was not sent, user-facing. Sent with no email, a refusal
    /// that names the email can only be the board's `require_email`: the form
    /// says it in the user's language, as it does for a required email left
    /// empty, where the server would say it in English, and the log says what
    /// to change. No other refusal names it (`POST /api/widget/ideas` validates
    /// an email only when one is sent).
    private func submitMessage(for error: Error, emailSent: Bool) -> String {
        if case .rateLimited(let retryAfter)? = error as? FeedzzieError {
            return Self.ideaLimitMessage(retryAfter: retryAfter)
        }
        if case .validation(let reason)? = error as? FeedzzieError, Self.isAboutTheDescription(reason) {
            return Self.descriptionTooShortMessage
        }
        guard !emailSent,
              case .validation(let reason)? = error as? FeedzzieError,
              reason.localizedCaseInsensitiveContains("email")
        else { return Self.message(for: error) }
        developerLog("""
        Feedzzie: this board requires an email (require_email is on), so the server refused an idea \
        sent without one. Set Feedzzie.config.emailField = .required, or turn off require_email in \
        the board's settings.
        """)
        return FZStrings.string("feedzzie.error.emailRequired")
    }

    /// The SDK's own words for a description the board does not take: it
    /// asks for one of at least ``BoardDescriptionRequirement/minimumLength``
    /// characters, which also covers a missing one.
    static var descriptionTooShortMessage: String {
        FZStrings.format("feedzzie.error.descriptionTooShort", BoardDescriptionRequirement.minimumLength)
    }

    /// Whether `reason`, the text of a 400 from `POST /api/widget/ideas`, is
    /// the server refusing the description: "Description is required" or
    /// "Description must be at least 20 characters".
    static func isAboutTheDescription(_ reason: String) -> Bool {
        reason.localizedCaseInsensitiveContains("description")
            && (reason.localizedCaseInsensitiveContains("required")
                || reason.localizedCaseInsensitiveContains("at least"))
    }

    /// What a 429 on sending an idea says: no more ideas can be sent for now
    /// and, from `retryAfter` (the `Retry-After` in seconds), about when to
    /// try again, rounded the way a person says it. It holds for every 429 of
    /// the endpoint, the board's daily limit of ideas per person as much as
    /// its hourly limit per network and its anti-fraud check, so it never
    /// says the person sent too many and never depends on the server's
    /// English.
    /// - Under an hour: in minutes, rounded up ("in about 5 minutes").
    /// - From an hour: in hours, to the nearest ("in about 5 hours" for
    ///   18,000 s, "in about 24 hours" for 86,400 s).
    /// - No `Retry-After`, or one that is not positive: "Try again later."
    static func ideaLimitMessage(retryAfter: TimeInterval?) -> String {
        guard let retryAfter, retryAfter > 0, retryAfter.isFinite else {
            return FZStrings.string("feedzzie.error.ideaLimit")
        }
        if retryAfter <= 3540 {
            let minutes = Int((retryAfter / 60).rounded(.up))
            return FZStrings.format("feedzzie.error.ideaLimit.minutes", minutes)
        }
        let hours = Int(min(retryAfter / 3600, 10_000).rounded())
        return FZStrings.format("feedzzie.error.ideaLimit.hours", max(1, hours))
    }

    /// Why a load failed, for the board's failure state: for a connection
    /// failure, the SDK's own localized "Check your connection and try
    /// again." (the system's description can be English, or "The operation
    /// couldn't be completed. (NSURLErrorDomain error -1005.)"); for a 5xx, a
    /// 429 or a response that does not read, its localized "The board isn't
    /// available right now. Try again later." (the client's own description
    /// is English, "Failed to decode the server response: …"); anything else
    /// as an alert would say it.
    private static func loadMessage(for error: Error) -> String {
        switch error as? FeedzzieError {
        case .network?:
            return FZStrings.string("feedzzie.list.loadError.connection")
        case .server?, .rateLimited?, .decoding?:
            return FZStrings.string("feedzzie.list.loadError.unavailable")
        default:
            return message(for: error)
        }
    }
}

// MARK: - The board's writes sent again

@available(iOS 16, macOS 13, *)
extension FeedbackListVM: FZUnsentVoteBoard {
    /// Whether the board shows the idea `ideaID` in its tab and order, or
    /// knows it from another: a vote sent again then shows in every one.
    func shows(ideaID: String) -> Bool {
        knownIdea(ideaID) != nil
    }

    /// Sends `vote` again as a tap on its row: a vote the server already has
    /// (the page's flags say so) needs no request; any other is drawn and
    /// sent, reconciled on a 409 or 404 so the count never counts it twice,
    /// kept drawn with no answer, and rolled back with no alert when the
    /// server refuses it: the person did not just tap.
    func resendVote(_ vote: FZUnsentVote) async -> FZResendOutcome {
        guard let idea = knownIdea(vote.ideaID) else { return .stop }
        let shows = votedByIdeaID[idea.id] == vote.voted
        // Drawn here (a tap with no answer, the copy): not the server's word.
        let drawn = shows && drawnUnsentVotes.contains(idea.id)
        if shows, !drawn, !votesInFlight.contains(idea.id) {
            Feedzzie.emit(vote.voted ? .voted(ideaID: idea.id) : .unvoted(ideaID: idea.id))
            return .done
        }
        switch await sendVote(vote.voted, on: idea, countAgrees: drawn, alerts: false, alreadyDrawn: drawn) {
        case .agreed: return .done
        case .noAnswer, .rateLimited: return .stop
        case .refused: return .refused
        }
    }

    func didResend(_ posted: PostedIdea) {
        show(posted)
    }
}
