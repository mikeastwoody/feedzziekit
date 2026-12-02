import Foundation

/// Whether the board of the configured key needs a description with each new
/// idea, as its `/config` says (`settings.require_description`,
/// ``WidgetConfig/Settings/requireDescription``). With it on, the server
/// refuses with a 400 an idea whose description is missing or shorter than
/// ``minimumLength`` characters, so the new-idea form marks the description
/// as required, counts its characters and keeps "Submit" disabled until it is
/// long enough (``SubmitIdeaView``), and ``FeedbackListVM`` checks it before
/// sending.
///
/// Off until `/config` answers, after a `/config` that fails, and when the
/// field is missing or unreadable, as from a server that predates it: the form
/// is then the one before the setting, and a refusal of the server still says
/// in the user's language what it needs. Each
/// ``Feedzzie/configure(apiKey:environment:)`` starts over, and nothing is
/// kept between launches.
@MainActor
final class BoardDescriptionRequirement: ObservableObject {
    /// The requirement the SDK's views observe, which the `/config` fetch of
    /// each ``Feedzzie/configure(apiKey:environment:)`` sets.
    static let shared = BoardDescriptionRequirement()

    /// The fewest characters the server takes in a required description.
    nonisolated static let minimumLength = 20

    /// `require_description`.
    @Published var isRequired = false

    init(isRequired: Bool = false) {
        self.isRequired = isRequired
    }

    /// What a `/config` that answered says. A value that does not change is
    /// not published, so an open form is redrawn only when it changes.
    func follow(_ settings: WidgetConfig.Settings) {
        if isRequired != settings.requireDescription {
            isRequired = settings.requireDescription
        }
    }

    /// The board of a new key says nothing yet, whatever an earlier one said.
    func reset() {
        if isRequired {
            isRequired = false
        }
    }

    /// The characters of `description` as the server counts them: Unicode
    /// code points of the text without its leading and trailing whitespace
    /// (its `Array.from(text.trim()).length`), so an emoji counts as one.
    nonisolated static func length(of description: String) -> Int {
        description.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
    }

    /// Whether the server takes `description` as a required description: at
    /// least ``minimumLength`` characters (``length(of:)``).
    nonisolated static func isLongEnough(_ description: String) -> Bool {
        length(of: description) >= minimumLength
    }
}
