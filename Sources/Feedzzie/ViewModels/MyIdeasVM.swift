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
///    whether each awaits review or is gone (rejected, deleted or private).
///
/// So each batch is one read when its ideas are all public and two at most,
/// and a device with nothing left to ask about sends nothing. Only the ideas'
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
/// load asked about, on a wait the record keeps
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

    private let store: SentIdeaStore
    private let unsent: UnsentWritesStore
    private var injectedClient: FeedzzieAPIClient?

    /// The screen of this device's own record.
    init() {
        store = .shared
        unsent = .shared
        ideas = store.shown
        unsentIdeas = unsent.ideasNewestFirst
        followUnsentIdeas()
    }

    /// **Test seam**: a client and a record, which carries the clock of the
    /// wait between loads, and the ideas waiting to be sent (in memory, empty,
    /// without one).
    init(client: FeedzzieAPIClient, store: SentIdeaStore, unsent: UnsentWritesStore? = nil) {
        self.store = store
        self.unsent = unsent ?? UnsentWritesStore(defaults: nil)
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
            for batch in batches {
                let rows = try await client.ideas(ids: batch)
                store.update(published: rows)
                let listed = Set(rows.map { $0.id.lowercased() })
                let unlisted = batch.filter { !listed.contains($0.lowercased()) }
                if !unlisted.isEmpty {
                    let reviews = try await client.reviewStatus(ideaIds: unlisted)
                    store.update(reviews: reviews)
                }
                ideas = store.shown
            }
            store.refreshCooldown.recordSuccess(waiting: FZRefreshCooldown.interval * batches.count)
            hasLoaded = true
        } catch {
            store.refreshCooldown.recordFailure()
            loadFailed = true
        }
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
struct FZMyIdeaLabel: Equatable {
    enum Badge: Equatable {
        case inReview
        case status(IdeaStatus)
        case notPublished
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
