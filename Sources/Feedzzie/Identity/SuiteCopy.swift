import Foundation

/// What a store keeps in memory of one key of the SDK's suite
/// (`com.feedzzie.sdk`), read from the suite again whenever the suite holds
/// something other than what the store last read or wrote there.
///
/// So an app that empties the suite while it runs, whole or key by key (an
/// "Erase all data"), empties the store too: the store's next read finds the
/// key gone, and its next write starts from that, never from the copy it had
/// before, so nothing erased comes back. Each read compares what the suite
/// holds with what the store last saw, and decodes it again only when it
/// changed.
///
/// A value set and not yet written (``write()``) stays until the suite
/// changes under it. With no suite (`nil`, tests), the value lives only in
/// memory.
@MainActor
final class FZSuiteCopy<Value> {
    private let defaults: UserDefaults?
    private let key: String
    private let decode: (Any?) -> Value
    private let encode: (Value) -> Any?
    /// What the suite held under ``key`` when the store last read or wrote it.
    private var seen: NSObject?
    private var cached: Value

    /// - Parameters:
    ///   - key: the fully qualified key.
    ///   - defaults: the SDK's suite, or `nil` to keep the value in memory.
    ///   - decode: the value from what the suite holds under `key`, `nil`
    ///     when it holds nothing.
    ///   - encode: what to write under `key`; `nil` removes it.
    init(
        _ key: String,
        in defaults: UserDefaults?,
        decode: @escaping (Any?) -> Value,
        encode: @escaping (Value) -> Any?
    ) {
        self.key = key
        self.defaults = defaults
        self.decode = decode
        self.encode = encode
        let stored = defaults?.object(forKey: key) as? NSObject
        seen = stored
        cached = decode(stored)
    }

    /// The value: what the suite holds now, or what the store set since and
    /// has not written yet.
    var value: Value {
        get {
            followSuite()
            return cached
        }
        set {
            cached = newValue
        }
    }

    /// Writes ``value`` under the key.
    func write() {
        guard let defaults else { return }
        defaults.set(encode(cached), forKey: key)
        seen = defaults.object(forKey: key) as? NSObject
    }

    /// Reads the key again when the suite holds something else than what was
    /// last read or written.
    private func followSuite() {
        guard let defaults else { return }
        let stored = defaults.object(forKey: key) as? NSObject
        guard stored != seen else { return }
        seen = stored
        cached = decode(stored)
    }
}

extension FZSuiteCopy {
    /// A list kept as JSON, each element that does not read left out.
    convenience init<Element: Codable>(list key: String, in defaults: UserDefaults?) where Value == [Element] {
        self.init(
            key,
            in: defaults,
            decode: { object in
                (object as? Data)
                    .flatMap { try? JSONDecoder().decode([FZLossy<Element>].self, from: $0) }?
                    .compactMap(\.value) ?? []
            },
            encode: { try? JSONEncoder().encode($0) }
        )
    }

    /// A set of strings kept as a sorted array.
    convenience init(strings key: String, in defaults: UserDefaults?) where Value == Set<String> {
        self.init(
            key,
            in: defaults,
            decode: { Set(($0 as? [String]) ?? []) },
            encode: { $0.sorted() }
        )
    }
}
