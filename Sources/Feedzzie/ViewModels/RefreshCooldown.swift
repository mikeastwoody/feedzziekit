import Foundation

/// Whether a pull to refresh loads its screen again: not while the screen's
/// last successful load is younger than ``interval``. Such a pull sends no
/// request and changes nothing the screen shows, so what is on screen stays
/// and the refresh control closes as soon as the pull ends.
///
/// A failed load does not count: it forgets the last success, so the pull
/// after a failure is sent at once. On the board and the roadmap only a pull
/// to refresh asks it; a first load, a next page and any load the SDK starts
/// on its own go out as before. A new status tab or order and coming back to
/// the board do not ask it either: on the board they follow its own minute
/// (``FZBoardFreshness``), so a new tab or order on a board whose "All" fits
/// one page, and a return within that minute, send nothing. Each screen's view
/// model keeps its own, so the board and the roadmap each have their own time:
/// a screen adds one, asks ``allowsRefresh`` from its pull, and calls
/// ``recordSuccess(waiting:)`` and ``recordFailure()`` where its load ends.
/// "My ideas" asks it from every load, opening the screen included, and keeps
/// it with the record it asks about (``SentIdeaStore/refreshCooldown``), so
/// opening the screen again within the wait sends nothing either.
///
/// It counts on the continuous clock, which goes on while the device sleeps
/// and ignores a change of the system's time.
struct FZRefreshCooldown {
    /// How long after a screen's last successful load a pull to refresh sends
    /// nothing: 10 seconds.
    ///
    /// The server allows 60 reads a minute per client IP, not per project, so
    /// everyone behind one carrier NAT shares those 60, in every app that uses
    /// FeedzzieKit; past them it answers 429. The reads are `GET /config`,
    /// `GET /ideas`, `GET /ideas/status`, `GET /ideas/{id}/comments`,
    /// `GET /votes` and `POST /votes/batch`.
    ///
    /// Measured (`RefreshCooldownTests`): a pull on the board sends 1 read,
    /// `GET /ideas`, when its ideas are the ones it already has; 1 more,
    /// `POST /votes/batch`, when a new idea comes, and 1 more,
    /// `GET /ideas/status`, while this device has an idea in review. That is
    /// 3 at most, plus a page for each page that ends in ideas hidden on this
    /// device. A pull on the roadmap sends 1, `GET /ideas` for 100 ideas. A
    /// load of "My ideas" (`MyIdeasTests`) asks about the ideas still in
    /// review or public, 20 to a batch: `GET /ideas?ids=`, and
    /// `GET /ideas/status` only for the ids it left out, so 1 or 2 reads a
    /// batch, and 10 at most with a full record (100 ideas, 5 batches); and,
    /// when some were merged into other ideas, one `GET /ideas?ids=` per 20
    /// of those other ideas, for their titles (`MergedIdeasTests`). The
    /// client sends any of them once more only after it failed (a 429, a 5xx,
    /// a lost connection).
    ///
    /// Without this, a person who pulls the board once a second sends 60
    /// reads a minute: the whole budget of their IP, alone, and everyone
    /// behind it gets a 429 until the minute ends. With 10 seconds one person
    /// gets at most 6 pulls a minute through: 6 reads, a tenth of the budget,
    /// when the ideas are the same, and 18, under a third, when every pull
    /// brings a new idea and one is in review. Two thirds stay for the others
    /// behind the same IP, whose boards make 3 to 6 reads when they open. At
    /// that worst, 5 seconds would let one person take 36 reads (60 %), and 3
    /// seconds all 60. A longer wait buys little: a board changes over
    /// minutes (a new idea waits for review, votes come slowly), and what the
    /// person does on it, a vote or a new idea, shows without a reload.
    ///
    /// "My ideas" waits this long for each batch its last load asked about:
    /// 10 seconds for up to 20 ideas, 50 with a full record, and as long for
    /// each batch of ideas it read the titles of. Each batch costs 2 reads at
    /// most, so one person gets at most 12 reads a minute through it, under
    /// the board's 18, however many ideas the record keeps.
    static let interval: Duration = .seconds(10)

    /// The time now: the continuous clock's, or a test's.
    private let now: () -> ContinuousClock.Instant

    /// When the screen last loaded successfully: `nil` before its first load
    /// and after a load that failed.
    private var lastSuccess: ContinuousClock.Instant?

    /// How long the last successful load holds a pull back.
    private var wait = Self.interval

    /// - Parameter now: the time now; tests pass a clock of their own.
    init(now: @escaping () -> ContinuousClock.Instant = { ContinuousClock().now }) {
        self.now = now
    }

    /// Whether a pull to refresh loads: before the screen's first successful
    /// load, after a load that failed, and once the last successful one is as
    /// old as the wait it recorded (``interval`` unless it said otherwise).
    var allowsRefresh: Bool {
        guard let lastSuccess else { return true }
        return lastSuccess.duration(to: now()) >= wait
    }

    /// Notes that the screen loaded successfully, now, and how long a pull
    /// waits after it: ``interval`` unless the screen's load costs more.
    mutating func recordSuccess(waiting wait: Duration = Self.interval) {
        lastSuccess = now()
        self.wait = wait
    }

    /// Notes that a load of the screen failed: the next pull is sent at once.
    mutating func recordFailure() {
        lastSuccess = nil
    }
}
