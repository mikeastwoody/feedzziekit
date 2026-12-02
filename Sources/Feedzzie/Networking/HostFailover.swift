import Foundation

/// What the SDK knows about the primary host of an API that has a fallback,
/// shared by every ``FeedzzieAPIClient`` in the process.
///
/// When a client cannot connect to its primary host (``FeedzzieAPIClient``
/// says which failures count), it sends the call to the fallback. Once the
/// fallback has answered, every client with that primary and that fallback
/// goes straight to the fallback. A read tests the primary every
/// ``stickiness`` (10 minutes); writes do not test it. After the 10 minutes,
/// the next read goes to the primary while writes stay on the fallback: if the
/// primary answers, every call goes back to it; if it fails and the fallback
/// answers, the 10 minutes start again. A blocked host thus costs a read one
/// failed connection every 10 minutes, not one per request, and an idea or a
/// vote is not the call that finds it still blocked.
///
/// Each fact belongs to a (primary, fallback) pair: clients that share a
/// primary but not its fallback neither read nor change each other's.
///
/// Everything is in memory, including whether a read has tested the primary
/// since the 10 minutes ended: nothing is written to disk and no new data is
/// kept. A relaunch starts from ``State/unknown``.
///
/// `@unchecked Sendable`: all mutable state is guarded by `lock`.
final class HostFailover: @unchecked Sendable {
    /// The one instance every client of the process shares, so the board and
    /// ``Feedzzie/isBoardReachable(apiKey:environment:session:)`` agree on the
    /// host when they have the same two hosts.
    static let shared = HostFailover()

    /// How long a fact about the primary holds: after it failed, how long
    /// every call goes to the fallback before a read tests the primary again;
    /// after it answered, how long its state counts as known.
    static let stickiness: TimeInterval = 10 * 60

    /// The timeout of a read's attempt against a primary whose state is
    /// ``State/unknown``, while a timeout would still move the call to the
    /// fallback, instead of the call's own (30 s for the board).
    ///
    /// Measured on 2026-11-10 (macOS, `URLSession`): against an address that
    /// drops packets, the attempt fails with `.timedOut` at its timeout
    /// (4.00 s for 4 s), and `FailoverRealPathTests` reaches a local fallback
    /// about 4 s after the call starts. A blocked host thus costs the board 4 s
    /// instead of 30 s, and the 5 s board check still gets an answer from the
    /// fallback. A healthy primary that takes longer than 4 s to start
    /// answering (a slow network, a cold server) sends that read to the
    /// fallback, which is the same service.
    static let unknownPrimaryTimeout: TimeInterval = 4

    /// What is known about a primary host.
    enum State: Equatable, Sendable {
        /// Nothing in the last ``HostFailover/stickiness``, or, for a read,
        /// a failover older than that: a read's first attempt uses
        /// ``HostFailover/unknownPrimaryTimeout``.
        case unknown
        /// It answered (any HTTP status) less than
        /// ``HostFailover/stickiness`` ago.
        case answered
        /// It failed to connect, and the fallback answered, less than
        /// ``HostFailover/stickiness`` ago: calls go to the fallback. For a
        /// write it holds after that too, until a read has tested the primary.
        case failedOver
    }

    private struct Entry {
        var state: State
        var since: Date
    }

    private struct Key: Hashable {
        let primary: String
        let fallback: String
    }

    private let lock = NSLock()
    private let now: @Sendable () -> Date
    private var entries: [Key: Entry] = [:]

    /// - Parameter now: the clock; tests move it instead of waiting.
    init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
    }

    /// The state of `primary`, as the primary of `fallback`, now, for a read
    /// (`isRead`) or a write. A state older than ``stickiness`` is
    /// ``State/unknown``, except ``State/failedOver`` for a write: only a read
    /// tests the primary again.
    func state(of primary: URL, fallback: URL, isRead: Bool) -> State {
        lock.withLock {
            guard let entry = entries[Self.key(primary, fallback)] else { return .unknown }
            if now().timeIntervalSince(entry.since) < Self.stickiness
                || (entry.state == .failedOver && !isRead) {
                return entry.state
            }
            return .unknown
        }
    }

    /// `primary` answered with an HTTP response.
    func primaryAnswered(_ primary: URL, fallback: URL) {
        set(.answered, for: primary, fallback: fallback)
    }

    /// `primary` failed to connect and `fallback` answered: the calls go to
    /// `fallback`, and a read tests `primary` again after ``stickiness``.
    func failedOver(_ primary: URL, fallback: URL) {
        set(.failedOver, for: primary, fallback: fallback)
    }

    /// `fallback` failed to connect too: nothing is known, and the next call
    /// tries the primary again rather than stay on a fallback that does not
    /// connect.
    func forget(_ primary: URL, fallback: URL) {
        _ = lock.withLock { entries.removeValue(forKey: Self.key(primary, fallback)) }
    }

    private func set(_ state: State, for primary: URL, fallback: URL) {
        let date = now()
        lock.withLock { entries[Self.key(primary, fallback)] = Entry(state: state, since: date) }
    }

    private static func key(_ primary: URL, _ fallback: URL) -> Key {
        Key(primary: primary.absoluteString, fallback: fallback.absoluteString)
    }
}
