import Foundation

/// On-device record of which ideas the user follows and which shipped ideas they
/// have already seen in the in-app "updates" badge.
///
/// The Feedzzie backend exposes **no "my subscriptions" endpoint**, so the SDK
/// tracks the followed set locally and crosses it with the changelog feed to
/// compute "ideas you followed that just shipped"
/// (``Feedzzie/pendingUpdates()``).
///
/// Backed by `UserDefaults` — this is **non-sensitive local UI state** (a set of
/// idea ids the user opted into, plus which shipped ideas they've dismissed),
/// unlike the anonymous id which stays in the Keychain (``AnonymousIdentity``).
/// A dedicated suite (`com.feedzzie.sdk`) namespaces the values; if that suite
/// can't be opened (unusual), it falls back to `.standard`. The stored keys are
/// fully qualified (`com.feedzzie.sdk.*`) so they never collide with the host
/// app's own defaults even on the `.standard` fallback.
///
/// Test-injectable: pass an isolated suite (the tests' `temporarySuiteName()`,
/// a suite in a temporary folder) so tests never touch the real store — or
/// each other's.
///
/// > Note: `@unchecked Sendable` because it wraps a `UserDefaults` reference,
/// > which Apple documents as thread-safe; the struct adds no mutable state of
/// > its own. Mirrors the codebase's other thread-safe-by-design wrappers.
struct SubscriptionStore: @unchecked Sendable {
    /// Fully-qualified keys under which the two id sets are persisted.
    private enum Key {
        static let subscribed = "com.feedzzie.sdk.subscribedIDs"
        static let seenShipped = "com.feedzzie.sdk.seenShippedIDs"
    }

    private let defaults: UserDefaults

    /// - Parameter defaults: the backing store. Defaults to a dedicated suite
    ///   (`com.feedzzie.sdk`), falling back to `.standard` if it can't be opened.
    init(defaults: UserDefaults = SubscriptionStore.defaultSuite()) {
        self.defaults = defaults
    }

    /// The name of the SDK's own suite, the one 0.2.4 used.
    private static let suiteName = "com.feedzzie.sdk"

    /// The folder that holds the SDK's suite instead of the account's
    /// preferences. `nil`, its value in every app, opens the suite by name.
    ///
    /// Tests only: they point it at a temporary folder before any store opens
    /// the suite, so that no test run writes `~/Library/Preferences`. A suite
    /// named by an absolute path is kept at that path.
    nonisolated(unsafe) static var suiteFolder: URL?

    /// The name that opens the SDK's suite: by its name with no folder, as in
    /// every app, or by its path in `folder`.
    static func suiteName(in folder: URL?) -> String {
        folder.map { $0.appendingPathComponent(suiteName).path } ?? suiteName
    }

    /// The dedicated production suite, or `.standard` when it can't be created.
    static func defaultSuite() -> UserDefaults {
        UserDefaults(suiteName: suiteName(in: suiteFolder)) ?? .standard
    }

    // MARK: - Followed ideas

    /// The set of idea ids the user is locally recorded as following.
    func subscribedIDs() -> Set<String> {
        readSet(Key.subscribed)
    }

    /// Records `id` as followed (idempotent).
    func markSubscribed(_ id: String) {
        var set = readSet(Key.subscribed)
        set.insert(id)
        writeSet(set, Key.subscribed)
    }

    /// Removes `id` from the followed set (idempotent).
    func markUnsubscribed(_ id: String) {
        var set = readSet(Key.subscribed)
        set.remove(id)
        writeSet(set, Key.subscribed)
    }

    // MARK: - Seen shipped ideas

    /// The set of shipped-idea ids the user has already seen in the updates badge.
    func seenShippedIDs() -> Set<String> {
        readSet(Key.seenShipped)
    }

    /// Marks `ids` as seen so they stop counting toward the pending-updates badge.
    /// A no-op for an empty list.
    func markSeenShipped(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        var set = readSet(Key.seenShipped)
        set.formUnion(ids)
        writeSet(set, Key.seenShipped)
    }

    // MARK: - Storage primitives

    private func readSet(_ key: String) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    private func writeSet(_ set: Set<String>, _ key: String) {
        defaults.set(Array(set), forKey: key)
    }
}
