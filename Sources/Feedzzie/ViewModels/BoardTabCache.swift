import Foundation

/// What a board longer than one page knows of each status tab and order it
/// showed: the ids of its ideas in the order shown, whether more pages
/// remain, the next page to ask for and when its first page last loaded.
///
/// Coming back to a tab within ``FZBoardFreshness/interval`` of that load
/// shows its ideas again, its pages included, with no request, and scrolling
/// on asks for the page after the last one loaded. Past it, the ideas show at
/// once and the first page loads again behind them, without dropping the
/// pages after it (``refreshFirstPage(_:hasMore:of:)``).
///
/// It holds ids only: the ideas themselves are the board's, one per id
/// (``FeedbackListVM``), so a vote shows in every tab without touching any
/// entry. In memory only, for as long as the board; at most one entry per
/// status tab and order ("All" and the statuses of ``IdeaStatus/flow``, by
/// the two ``IdeaSort`` orders).
struct FZBoardTabCache {
    /// A status tab (`nil` for "All") and an order.
    struct Key: Hashable {
        let status: IdeaStatus?
        let sort: IdeaSort
    }

    /// What the board knows of one tab and order.
    struct Entry: Equatable {
        /// The ideas' ids, in the order shown: the server's, page after page.
        var ids: [String]
        /// Whether more pages remain after ``nextPage`` - 1.
        var hasMore: Bool
        /// The page a scroll to the end asks for.
        var nextPage: Int
        /// When its first page last loaded.
        var loadedAt: ContinuousClock.Instant
    }

    /// The time now: the continuous clock's, or a test's.
    private let now: () -> ContinuousClock.Instant

    private var entries: [Key: Entry] = [:]

    /// - Parameter now: the time now; tests pass a clock of their own.
    init(now: @escaping () -> ContinuousClock.Instant = { ContinuousClock().now }) {
        self.now = now
    }

    /// What the board knows of `key`, or `nil` before its first page loaded.
    func entry(for key: Key) -> Entry? {
        entries[key]
    }

    /// Whether the first page of `key` loaded less than
    /// ``FZBoardFreshness/interval`` ago: never before it loaded.
    func isRecent(_ key: Key) -> Bool {
        guard let entry = entries[key] else { return false }
        return entry.loadedAt.duration(to: now()) < FZBoardFreshness.interval
    }

    /// Notes that the first page of `key` loaded now with `ids`, the ids
    /// the board shows, and returns the entry.
    ///
    /// The pages loaded after it are dropped: a full load (``FeedbackListVM/loadInitial()``,
    /// a pull, "Try again") starts the tab again from its first page.
    @discardableResult
    mutating func storeFirstPage(_ ids: [String], hasMore: Bool, of key: Key) -> Entry {
        let entry = Entry(ids: ids, hasMore: hasMore, nextPage: 2, loadedAt: now())
        entries[key] = entry
        return entry
    }

    /// Notes that the first page of `key` loaded again now with `ids`, and
    /// returns the entry, keeping the pages loaded after it: the ids of the
    /// first page in the server's new order, then the others the tab showed,
    /// in their order, each once. An idea that left the first page stays
    /// right after it, where the server now puts it unless it is gone.
    ///
    /// When the first page says no more remain (`hasMore` false), the tab is
    /// that page alone. With no entry, it is ``storeFirstPage(_:hasMore:of:)``.
    @discardableResult
    mutating func refreshFirstPage(_ ids: [String], hasMore: Bool, of key: Key) -> Entry {
        guard let old = entries[key], hasMore else {
            return storeFirstPage(ids, hasMore: hasMore, of: key)
        }
        let first = Set(ids)
        let pagesLoaded = old.nextPage > 2
        let entry = Entry(
            ids: ids + old.ids.filter { !first.contains($0) },
            hasMore: pagesLoaded ? old.hasMore : hasMore,
            nextPage: old.nextPage,
            loadedAt: now()
        )
        entries[key] = entry
        return entry
    }

    /// Notes the ids `key` shows now and what its last page said, keeping
    /// the time of its first page: a next page that loaded, or a new idea.
    mutating func update(_ key: Key, ids: [String], hasMore: Bool, nextPage: Int) {
        guard var entry = entries[key] else { return }
        entry.ids = ids
        entry.hasMore = hasMore
        entry.nextPage = nextPage
        entries[key] = entry
    }

    /// Puts `id`, an idea sent from the board, first in every tab of
    /// `status` ("All" included) that does not show it yet, as the tab shown
    /// does.
    mutating func insertFirst(_ id: String, status: IdeaStatus) {
        for (key, var entry) in entries where key.status == nil || key.status == status {
            guard !entry.ids.contains(id) else { continue }
            entry.ids.insert(id, at: 0)
            entries[key] = entry
        }
    }

    /// Forgets every tab: a board that now fits one page, or one the server
    /// refused.
    mutating func removeAll() {
        entries = [:]
    }
}
