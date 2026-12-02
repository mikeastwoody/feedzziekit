import Foundation

/// The version of this SDK, sent with every request in the
/// ``header`` header so the Feedzzie backend can tell which SDK a request
/// comes from.
///
/// It is the SDK's version, never the host app's: every app built with this
/// release of FeedzzieKit sends the same value. It names no person, device or
/// app. A test ties it to the newest version section of `CHANGELOG.md`, so a
/// release cannot ship with the number of the one before.
enum FZSDKVersion {
    /// This release of FeedzzieKit, as its tag and its newest `CHANGELOG.md`
    /// section name it.
    static let current = "0.4.2"

    /// The request header that carries ``current``.
    static let header = "X-Feedzzie-SDK-Version"
}
