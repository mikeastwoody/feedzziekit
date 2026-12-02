import Foundation

/// What the board of the configured key does with a new idea, as its
/// `/config` says (`settings.require_approval`,
/// ``WidgetConfig/Settings/requireApproval``). The new-idea form observes it
/// and shows the board rules that match (``SubmitIdeaView/rulesKey(for:)``),
/// so an open form changes its rules as soon as `/config` answers.
@MainActor
final class BoardApproval: ObservableObject {
    /// The setting the SDK's views observe, which the `/config` fetch of each
    /// ``Feedzzie/configure(apiKey:environment:)`` sets.
    static let shared = BoardApproval()

    /// What `/config` said of `require_approval`.
    enum Setting: Equatable, Sendable {
        /// `/config` has not answered since the last `configure`, or failed:
        /// the SDK cannot tell what the board does.
        case unknown
        /// `/config` answered, with `require_approval` as it sent it: `nil`
        /// when it sent nothing readable for it, as a server that predates the
        /// field does.
        case answered(requireApproval: Bool?)
    }

    @Published var setting: Setting = .unknown
}
