import Combine
import Foundation

/// Drives "My ideas": what this device sent (``SentIdeaStore``), and how each
/// idea stands now.
///
/// The screen shows the record at once, as it stood the last time, and then
/// asks the server how each idea still in review or public stands, 20 ids to
/// a request (``FeedzzieAPIClient/maxIdsPerRead``), newest first; one not
/// published is in a final state and is not asked about again:
/// 1. `GET /api/widget/ideas?ids=` answers the public ones, with their status
///    and votes;
/// 2. only for the ids it left out, `GET /api/widget/ideas/status` says
///    whether each awaits review or is gone (rejected, deleted or private),
///    and, for one the team merged into another idea, which (`merged_into`).
///
/// So each batch is one read when its ideas are all public and two at most,
/// and a device with nothing left to ask about sends nothing. When some ideas
/// were merged, one more read, `GET /api/widget/ideas?ids=`, asks for the
/// ideas they were merged into, 20 to a request, for their titles; one the
/// load already listed (an idea this device sent) is not asked again. A
/// merged idea stays among those asked about: its main idea can go, and then
/// the server says it is gone without `merged_into`, not published. Only the ideas'
/// ids leave the device. A load that fails keeps what the record had, says so
/// on the screen and shows no alert. Each load runs in its own task, so
/// leaving the screen does not cancel it, and one at a time on the record
/// (``SentIdeaStore/runningLoad``): a load asked for while another runs, from
/// any screen, waits for it and takes what it left instead of sending again.
/// So a load that has started ends in the wait or its failure, and loads that
/// overlap send once.
///
/// Every load waits for the last successful one, the screen's opening and its
/// pull to refresh alike: ``FZRefreshCooldown/interval`` for each batch that
/// load asked about, the main ideas' batches included, on a wait the record keeps
/// (``SentIdeaStore/refreshCooldown``), so the screen opened again within it
/// shows what the record has and sends nothing. A load after a failed one goes
/// out at once.
///
/// Above them, the ideas that got no answer when the person sent them
/// (``UnsentWritesStore``), newest first: waiting to be sent, or refused by
/// the board when they were sent again. They are only this device's, so the
/// screen asks the server nothing about them.
@available(iOS 16, macOS 13, *)
@MainActor
final class MyIdeasVM: ObservableObject {
    /// The ideas this device sent that the screen can draw, newest first.
    @Published private(set) var ideas: [SentIdea]

    /// The ideas waiting to be sent, or refused when they were, newest first:
    /// the screen draws them above ``ideas``.
    @Published private(set) var unsentIdeas: [FZUnsentIdea]

    /// `true` while the server is asked how the ideas stand.
    @Published private(set) var isLoading = false

    /// Whether the last load failed even after the client sent it once more.
    /// The ideas stay as the record had them.
    @Published private(set) var loadFailed = false

    /// Whether the record is as a successful load left it: this screen's, one
    /// it waited for, or one within the wait before it opened.
    @Published private(set) var hasLoaded = false

    /// The idea a tapped merged row opened, while its detail is shown: the
    /// idea it was merged into.
    @Published var openedIdea: Idea?

    private let store: SentIdeaStore
    private let unsent: UnsentWritesStore
    private var injectedClient: FeedzzieAPIClient?
    /// The board that pushed the screen, whose votes an opened idea shows and
    /// casts, and whose rows a merged row can open when no load read its
    /// main idea.
    private(set) weak var board: FeedbackListVM?

    /// The screen of this device's own record, pushed from `board`.
    init(board: FeedbackListVM? = nil) {
        store = .shared
        unsent = .shared
        self.board = board
        ideas = store.shown
        unsentIdeas = unsent.ideasNewestFirst
        followUnsentIdeas()
    }

    /// **Test seam**: a client and a record, which carries the clock of the
    /// wait between loads, and the ideas waiting to be sent (in memory, empty,
    /// without one).
    init(
        client: FeedzzieAPIClient,
        store: SentIdeaStore,
        unsent: UnsentWritesStore? = nil,
        board: FeedbackListVM? = nil
    ) {
        self.store = store
        self.unsent = unsent ?? UnsentWritesStore(defaults: nil)
        self.board = board
        injectedClient = client
        ideas = store.shown
        unsentIdeas = self.unsent.ideasNewestFirst
        followUnsentIdeas()
    }

    /// Follows the ideas waiting to be sent: a re-send that ends while the
    /// screen is open shows at once, the idea sent among the record's.
    private func followUnsentIdeas() {
        following = unsent.ideasChanges
            .sink { [weak self] waiting in
                guard let self else { return }
                unsentIdeas = Array(waiting.reversed())
                ideas = store.shown
            }
    }

    /// The subscription of ``followUnsentIdeas()``.
    private var following: AnyCancellable?

    /// Whether the ideas waiting to be sent are read from a suite: never for
    /// the test seam's screen without a store.
    var unsentPersists: Bool { unsent.persists }

    // MARK: - Opening a merged idea

    /// The idea a row of `idea` opens: the one it was merged into, as the
    /// last load or the board listed it. `nil` for every other row, which
    /// opens nothing, and for a merged one whose main idea no read of this
    /// session listed.
    func ideaOpened(by idea: SentIdea) -> Idea? {
        guard let main = idea.mainIdeaID else { return nil }
        return store.mainIdea(of: idea) ?? board?.idea(id: main)
    }

    /// Opens the idea `idea` was merged into: the row was tapped. Nothing for
    /// any other row.
    func open(_ idea: SentIdea) {
        guard let main = ideaOpened(by: idea) else { return }
        openedIdea = main
    }

    /// Whether the screen shows its empty state: nothing to draw, and nothing
    /// left to ask about (an id kept without its title shows once the server
    /// lists it, so it waits for a successful load).
    var showsEmptyState: Bool {
        ideas.isEmpty && unsentIdeas.isEmpty && (hasLoaded || store.ids.isEmpty)
    }

    /// Whether the screen shows its spinner: nothing to draw and no empty
    /// state, only while a load runs. After a failed load with nothing to
    /// draw, only the notice and its "Try again" show.
    var showsSpinner: Bool {
        ideas.isEmpty && unsentIdeas.isEmpty && !showsEmptyState && isLoading
    }

    // MARK: - Loading

    /// Asks the server how every idea still in review or public stands, batch
    /// after batch, and shows each batch's answer as it arrives; within the
    /// wait after the last successful load it sends nothing and changes
    /// nothing. While another load of the record runs, it waits for that one
    /// and takes its rows and whether it failed.
    func load() async {
        unsentIdeas = unsent.ideasNewestFirst
        if let running = store.runningLoad {
            isLoading = true
            loadFailed = false
            await running.value
            isLoading = false
            ideas = store.shown
            let succeeded = !store.refreshCooldown.allowsRefresh
            loadFailed = !succeeded
            if succeeded {
                hasLoaded = true
            }
            return
        }
        let batches = store.idsToAsk.fzBatches(of: FeedzzieAPIClient.maxIdsPerRead)
        guard !batches.isEmpty else {
            ideas = store.shown
            loadFailed = false
            return
        }
        guard store.refreshCooldown.allowsRefresh else {
            hasLoaded = true
            return
        }
        isLoading = true
        loadFailed = false
        let running = Task { await ask(batches) }
        store.runningLoad = running
        await running.value
        store.runningLoad = nil
        isLoading = false
        ideas = store.shown
    }

    /// One load: every batch, then the wait it earns or its failure.
    private func ask(_ batches: [[String]]) async {
        do {
            let client = try resolveClient()
            var listedRows: [String: Idea] = [:]
            for batch in batches {
                let rows = try await client.ideas(ids: batch)
                store.update(published: rows)
                for row in rows { listedRows[row.id.lowercased()] = row }
                let listed = Set(rows.map { $0.id.lowercased() })
                let unlisted = batch.filter { !listed.contains($0.lowercased()) }
                if !unlisted.isEmpty {
                    let reviews = try await client.reviews(ideaIds: unlisted)
                    store.update(reviews: reviews)
                }
                ideas = store.shown
            }
            let mainBatches = try await readMainIdeas(with: client, listed: listedRows)
            store.refreshCooldown.recordSuccess(waiting: FZRefreshCooldown.interval * (batches.count + mainBatches))
            hasLoaded = true
        } catch {
            store.refreshCooldown.recordFailure()
            loadFailed = true
        }
    }

    /// Reads the ideas those kept were merged into, for their titles: those
    /// the load already listed from `listed`, the others 20 to a request.
    /// - Returns: how many requests it sent.
    private func readMainIdeas(with client: FeedzzieAPIClient, listed: [String: Idea]) async throws -> Int {
        let mainIDs = store.mainIdeaIDs
        guard !mainIDs.isEmpty else { return 0 }
        let known = mainIDs.filter { listed[$0.lowercased()] != nil }
        store.update(mainIdeas: known.compactMap { listed[$0.lowercased()] }, asked: known)
        let batches = mainIDs.filter { listed[$0.lowercased()] == nil }.fzBatches(of: FeedzzieAPIClient.maxIdsPerRead)
        for batch in batches {
            let rows = try await client.ideas(ids: batch)
            store.update(mainIdeas: rows, asked: batch)
        }
        ideas = store.shown
        return batches.count
    }

    private func resolveClient() throws -> FeedzzieAPIClient {
        if let injectedClient { return injectedClient }
        return try Feedzzie.requireRuntime().client
    }
}

// MARK: - What each row says

/// What a row of "My ideas" says under its title, and its label.
///
/// - In review: when it was sent ("Sent today", "Sent yesterday", "Sent
///   Oct 28"), "In review".
/// - Public: "Published · 58 votes", and its status ("Open"), as the board's
///   badge shows it (none when ``FeedzzieConfig/statusBadge`` hides them).
/// - Gone: "Not published", and why as far as the server tells: it never was
///   on the board (rejected, deleted or made private before it was public),
///   or it was and is no longer. The server does not say why it was rejected,
///   so the row does not either.
/// - Merged into another idea (gone with `merged_into`): "Merged into
///   “Dark mode”", with the main idea's title as the last read listed it, or
///   "Merged into another idea" while none did; and "Merged". Never "Not
///   published".
struct FZMyIdeaLabel: Equatable {
    enum Badge: Equatable {
        case inReview
        case status(IdeaStatus)
        case notPublished
        /// "Merged": the team merged the idea into another.
        case merged
        /// "Waiting to send": an idea that got no answer, kept to send again.
        case unsent
        /// "Not sent": the board refused it when it was sent again.
        case notSent
    }

    let detail: String?
    let badge: Badge?

    /// The label of `idea`, dated against `now` in `calendar` and `locale`.
    @MainActor
    static func label(
        for idea: SentIdea,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current,
        showsStatus: Bool = Feedzzie.config.statusBadge == .show
    ) -> FZMyIdeaLabel {
        switch idea.review {
        case .inReview:
            return FZMyIdeaLabel(detail: sent(idea.sentAt, now: now, calendar: calendar, locale: locale), badge: .inReview)
        case .published:
            let published = FZStrings.string("feedzzie.myIdeas.published")
            let detail = idea.voteCount.map { "\(published) · \(FZStrings.format("feedzzie.vote.count", $0))" } ?? published
            let badge = showsStatus ? idea.status.map(Badge.status) : nil
            return FZMyIdeaLabel(detail: detail, badge: badge)
        case .notPublished where idea.mainIdeaID != nil:
            return FZMyIdeaLabel(detail: merged(into: idea.mergedIntoTitle), badge: .merged)
        case .notPublished:
            let key = idea.wasPublished ? "feedzzie.myIdeas.removed.detail" : "feedzzie.myIdeas.notPublished.detail"
            return FZMyIdeaLabel(detail: FZStrings.string(key), badge: .notPublished)
        case .unknown:
            return FZMyIdeaLabel(detail: sent(idea.sentAt, now: now, calendar: calendar, locale: locale), badge: nil)
        }
    }

    /// The label of `idea`, which got no answer when it was sent: "Saved
    /// today" and "Waiting to send"; or, refused by the board when it was
    /// sent again, "The board didn't accept it" and "Not sent".
    static func label(
        forUnsent idea: FZUnsentIdea,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> FZMyIdeaLabel {
        switch idea.state {
        case .pending:
            let detail = day(idea.savedAt, keys: "feedzzie.myIdeas.saved", now: now, calendar: calendar, locale: locale)
            return FZMyIdeaLabel(detail: detail, badge: .unsent)
        case .rejected:
            return FZMyIdeaLabel(detail: FZStrings.string("feedzzie.myIdeas.notSent.reason"), badge: .notSent)
        }
    }

    /// "Merged into “Dark mode”" with the main idea's `title`, or "Merged
    /// into another idea" without one (never an empty quote).
    static func merged(into title: String?) -> String {
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return FZStrings.string("feedzzie.myIdeas.merged.detail.untitled") }
        return FZStrings.format("feedzzie.myIdeas.merged.detail", title)
    }

    /// "Sent today", "Sent yesterday" or "Sent" and the day (with the year
    /// when it is not this one's); `nil` without a date.
    static func sent(_ date: Date?, now: Date, calendar: Calendar, locale: Locale) -> String? {
        guard let date else { return nil }
        return day(date, keys: "feedzzie.myIdeas.sent", now: now, calendar: calendar, locale: locale)
    }

    /// `<keys>.today`, `<keys>.yesterday`, or `<keys>.date` with the day
    /// (and the year when it is not this one's).
    private static func day(_ date: Date, keys: String, now: Date, calendar: Calendar, locale: Locale) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return FZStrings.string("\(keys).today")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return FZStrings.string("\(keys).yesterday")
        }
        var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .day()
            .month(.abbreviated)
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) {
            style = style.year()
        }
        return FZStrings.format("\(keys).date", date.formatted(style))
    }
}
