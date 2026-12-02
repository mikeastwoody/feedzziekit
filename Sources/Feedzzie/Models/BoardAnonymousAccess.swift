import Foundation

/// What the board of the configured key lets an anonymous person do, as its
/// `/config` says (`settings.allow_anonymous_votes` and
/// `settings.allow_anonymous_submissions`). The server refuses with a 403 what
/// it does not allow, so the SDK's views observe this and do not offer it: with
/// ``allowsSubmissions`` off the board has no "+", and with ``allowsVotes`` off
/// the vote is a number and not a control.
///
/// Everything is allowed until `/config` answers, after a `/config` that fails,
/// and for a field it leaves out or sends unreadable
/// (``WidgetConfig/Settings/whenTheServerSaysNothing``): with no word from the
/// server the board shows as it does on a board with both on. Each
/// ``Feedzzie/configure(apiKey:environment:)`` starts over, and nothing is kept
/// between launches.
@MainActor
final class BoardAnonymousAccess: ObservableObject {
    /// The access the SDK's views observe, which the `/config` fetch of each
    /// ``Feedzzie/configure(apiKey:environment:)`` sets.
    static let shared = BoardAnonymousAccess()

    /// `allow_anonymous_votes`.
    @Published var allowsVotes = true
    /// `allow_anonymous_submissions`.
    @Published var allowsSubmissions = true

    /// What a `/config` that answered says.
    func follow(_ settings: WidgetConfig.Settings) {
        allowsVotes = settings.allowAnonymousVotes
        allowsSubmissions = settings.allowAnonymousSubmissions
    }

    /// The board of a new key says nothing yet, whatever an earlier one said.
    func reset() {
        allowsVotes = true
        allowsSubmissions = true
    }
}
