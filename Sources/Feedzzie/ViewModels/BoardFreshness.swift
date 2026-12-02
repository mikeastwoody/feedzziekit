import Foundation

/// Whether the board's ideas are recent: its last successful load of a first
/// page is younger than ``interval``.
///
/// While they are, coming back to the board (from an idea, from "My ideas")
/// loads nothing, and on a board whose "All" fits one page a new status tab or
/// order loads nothing either: its ideas come from "All", filtered and ordered
/// on the device (``FeedbackListVM/setStatusFilter(_:)``). Past it, the board
/// shows what it has at once and loads again behind it. ``FeedbackListVM/loadInitial()``,
/// a pull to refresh (with its own wait, ``FZRefreshCooldown``) and "Try again"
/// always load.
///
/// A load that fails changes nothing: the board's last successful one keeps
/// its age, so a board the server does not answer is not asked again on every
/// tab or every return. "Try again" and a pull are there for that.
///
/// It counts on the continuous clock, which goes on while the device sleeps
/// and ignores a change of the system's time, as ``FZRefreshCooldown`` does.
struct FZBoardFreshness {
    /// How long the board's last successful load counts as recent: 60
    /// seconds.
    ///
    /// Once a refresh shows nothing until its answer arrives, it costs at
    /// most one read a minute (`GET /ideas`, and `POST /votes/batch` only for
    /// ideas the board has not seen), out of the 60 reads a minute per IP the
    /// server allows. What the person does on the board, a vote or a new
    /// idea, shows at once without a load. The price: an idea whose status
    /// changed on the server can stay under its old tab for up to this long,
    /// and a pull to refresh, after its 10 seconds, brings it at once.
    static let interval: Duration = .seconds(60)

    /// The time now: the continuous clock's, or a test's.
    private let now: () -> ContinuousClock.Instant

    /// When the board last loaded a first page successfully: `nil` before.
    private var lastSuccess: ContinuousClock.Instant?

    /// - Parameter now: the time now; tests pass a clock of their own.
    init(now: @escaping () -> ContinuousClock.Instant = { ContinuousClock().now }) {
        self.now = now
    }

    /// Whether the board's last successful load is younger than
    /// ``interval``: never before its first one.
    var isRecent: Bool {
        guard let lastSuccess else { return false }
        return lastSuccess.duration(to: now()) < Self.interval
    }

    /// Notes that the board loaded a first page successfully, now.
    mutating func recordSuccess() {
        lastSuccess = now()
    }
}
