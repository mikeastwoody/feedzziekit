import Foundation
import os

extension KeyedDecodingContainer {
    /// The value at `key`, or `fallback` when the server left it out, sent
    /// `null` or sent something that does not read as a `T`.
    ///
    /// For a field a screen can do without: what the server adds or changes
    /// later must not cost the whole response, which would leave the board
    /// unable to open on an app already in people's hands. A field a row cannot
    /// be drawn without (an idea's id or title) keeps throwing.
    func value<T: Decodable>(_ key: Key, or fallback: @autoclosure () -> T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback()
    }

    /// The array at `key`, each element read on its own: one that does not
    /// read as a `T` (a required field missing or of another type, `null`) is
    /// left out and the others are kept, so one damaged idea never costs the
    /// board every other. Each one left out is written to the console
    /// (``FZSkippedElement``). The key itself stays required: a response
    /// without the array, or with something else in its place, throws.
    ///
    /// - Parameter element: what one element is, for the console ("idea").
    /// - Returns: the elements that read, and how many were left out.
    func elements<T: Decodable>(_ type: T.Type, forKey key: Key, element: String) throws -> (values: [T], leftOut: Int) {
        let attempts = try decode([FZLossy<T>].self, forKey: key)
        for case .failure(let error) in attempts.map(\.result) {
            FZSkippedElement.log(FZSkippedElement.message(element: element, error: error))
        }
        let values = attempts.compactMap(\.value)
        return (values, attempts.count - values.count)
    }
}

/// One element of a JSON array read as a `Value`, or why it does not read.
/// Decoding it never throws, so one damaged element costs only itself.
struct FZLossy<Value: Decodable>: Decodable {
    let result: Result<Value, any Error>

    /// The element, or `nil` when it does not read.
    var value: Value? { try? result.get() }

    init(from decoder: any Decoder) throws {
        result = Result { try Value(from: decoder) }
    }
}

/// What the console says of an element of a response left out because it
/// does not read: the unified log, subsystem `com.feedzzie.sdk`, category
/// `decoding`. It names the field and what was wrong with it, never a value
/// the server sent: a `DecodingError`'s description can carry one (a date
/// that does not parse is quoted in it), so it is never written.
enum FZSkippedElement {
    static func message(element: String, error: any Error) -> String {
        "Feedzzie: left out an \(element) of the server's response that this SDK cannot read (\(reason(for: error))); the others are shown."
    }

    /// The field at fault and what was wrong with it, from the error's
    /// coding path: key names only.
    static func reason(for error: any Error) -> String {
        guard let error = error as? DecodingError else { return "it does not read" }
        switch error {
        case .keyNotFound(let key, _):
            return "`\(key.stringValue)` is missing"
        case .valueNotFound(_, let context):
            return "\(field(context.codingPath)) is null"
        case .typeMismatch(_, let context):
            return "\(field(context.codingPath)) is of another type"
        case .dataCorrupted(let context):
            return "\(field(context.codingPath)) does not read"
        @unknown default:
            return "it does not read"
        }
    }

    /// The field `path` ends at, or "it" when it ends at the element itself
    /// (a position in the list, or nothing).
    private static func field(_ path: [any CodingKey]) -> String {
        guard let last = path.last, last.intValue == nil else { return "it" }
        return "`\(last.stringValue)`"
    }

    static func log(_ message: String) {
        Logger(subsystem: "com.feedzzie.sdk", category: "decoding").error("\(message, privacy: .public)")
    }
}
