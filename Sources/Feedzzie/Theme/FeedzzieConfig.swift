import Foundation

/// Behavioural configuration the UI layer reads when rendering the Feedzzie views.
///
/// The defaults ask for the least: no email, no comments, and the board's rules
/// before the first idea. ``showBranding`` is the only value the remote
/// ``WidgetConfig`` can set after ``Feedzzie/configure(apiKey:environment:)``
/// loads it, and every field can be overridden by the integrator (e.g.
/// `Feedzzie.config.emailField = .required`).
@MainActor
public struct FeedzzieConfig: Sendable {
    /// How the email field behaves when submitting an idea.
    ///
    /// ``EmailFieldRequirement/none`` by default, and always what you set: the
    /// board's `require_email` setting neither raises nor lowers it. On a board
    /// with `require_email` on, set it to ``EmailFieldRequirement/required``.
    /// Left at ``EmailFieldRequirement/none`` the form has no email field, so
    /// the server refuses every idea: the form keeps what the user wrote and
    /// says an email is required, and the SDK logs what to change.
    public var emailField: EmailFieldRequirement

    /// Whether tapping an already-voted item removes the vote
    /// (`DELETE /api/widget/votes`).
    public var allowUndoVote: Bool

    /// Whether to render the status badge on ideas.
    public var statusBadge: Visibility

    /// Whether to render the comments on the idea detail: the comment section,
    /// the composer, and the comment count in the idea's metadata row.
    ///
    /// ``Visibility/hide`` by default: comments are public text from your users,
    /// so turn them on once your team can moderate them.
    public var commentSection: Visibility

    /// Whether the SDK shows and drives the **closed loop** ("you asked, we
    /// built"): the "notify me when it ships" bell on the idea detail, the
    /// updates bell on the board, auto-subscribe on vote, the
    /// ``Feedzzie/ChangelogView`` / ``Feedzzie/ChangelogScreen`` feed, and the
    /// `POST /api/widget/subscriptions/batch` and `GET /api/widget/changelog`
    /// calls that feed them.
    ///
    /// Internal, and always ``Visibility/hide`` for an app: those routes do not
    /// exist on the server. Only the SDK's own tests turn it on.
    var closedLoop: Visibility = .hide

    /// When `true`, casting a vote also subscribes the user to that idea's ship
    /// notification (best-effort). Internal, like ``closedLoop``, and
    /// only takes effect while ``closedLoop`` is ``Visibility/show``.
    var autoSubscribeOnVote = false

    /// Whether to render the "Powered by Feedzzie" branding footer, with the
    /// Feedzzie sign, at the end of the feedback board's list, of the roadmap
    /// and of the new-idea sheet.
    ///
    /// Default is derived from `WidgetConfig.settings.show_branding` (which is
    /// `true` for free organizations). Assigning to this from integrator code
    /// marks it as an explicit override, so a later async server default
    /// (fetched by ``Feedzzie/configure(apiKey:environment:)``) will not clobber
    /// it — set `Feedzzie.config.showBranding = false` to force white-label off
    /// regardless of the server value. Paid organizations typically ship
    /// `show_branding: false` server-side instead.
    ///
    /// Passing `showBranding: false` to `init` counts as assigning it. Passing
    /// `true`, the default, counts as not set, so a `/config` that resolves
    /// later sets it: to keep `true` against the server, assign it. The SDK
    /// keeps no copy of the server's value, so a whole ``FeedzzieConfig`` with
    /// the default, assigned after it resolves, overwrites the server's value
    /// until the next ``Feedzzie/configure(apiKey:environment:)``: build it
    /// alongside `configure`, or assign single properties.
    public var showBranding: Bool {
        didSet { _showBrandingOverridden = true }
    }

    /// `true` once the integrator has explicitly assigned ``showBranding``, or
    /// has passed `init` a value other than the default. While it is `false`, a
    /// server default can apply.
    internal private(set) var _showBrandingOverridden = false

    /// The navigation title of ``Feedzzie/FeedbackListView`` — and so of
    /// ``Feedzzie/FeedbackScreen`` and the UIKit
    /// `Feedzzie.makeFeedbackViewController()` that host it.
    ///
    /// `nil` (the default) keeps the SDK's own localized title ("Feedback").
    /// Set it to your app's own wording, localized by your app, e.g.
    /// `Feedzzie.config.boardTitle = String(localized: "Suggestions & roadmap")`.
    /// An empty or whitespace-only string also keeps the default.
    public var boardTitle: String?

    /// Your app's support address, for the "Report" action on each idea.
    ///
    /// When set, the idea detail shows a discreet "Report" under the idea.
    /// Reporting hides the idea on this device at once and closes its detail.
    /// When the device can send mail from the Mail app, it opens a mail to
    /// this address about that idea in the user's mail app (a `mailto:` link),
    /// with the idea's title and identifier and your app's name already
    /// written, in the user's language. When it cannot, an alert gives the
    /// address and the idea's identifier, with "Copy address", "Open email
    /// app" and "OK".
    /// "Show hidden ideas", in the board's sort menu, shows it again.
    ///
    /// `nil` (the default), or a blank string, leaves the action out.
    public var supportEmail: String?

    /// Whether the new-idea form asks the user to agree to the board's rules
    /// before their first idea (Apple's guideline 1.2).
    ///
    /// When `true`, the form shows a "Board rules" section: zero tolerance for
    /// objectionable content and abusive users, no personal information, and
    /// removal and blocking for whoever breaks them. It says what the board does
    /// with a new idea as its `/config` reports it (`require_approval`): every
    /// idea reviewed before it is public, when the project has approval turned
    /// on, or public as soon as it is sent, when it does not. From a server
    /// that answers without `require_approval`, the form promises the review,
    /// as 0.3.0 did with every board. Until `/config` answers, or if it fails,
    /// the rules say nothing of when an idea is public; an open form changes
    /// them as soon as `/config` answers. Until the user turns on "I agree to
    /// the board rules", "Submit" stays disabled. Once an idea is sent, the
    /// agreement is kept on this device and the section shows only the rules,
    /// until the SDK's rules change and ask for it again; a board that turns
    /// approval on or off does not ask again. The text comes in every language
    /// the SDK ships.
    ///
    /// `true` by default; `false` leaves the rules out of the form.
    public var requiresRulesAcceptance: Bool

    /// Whether the board's bar shows the bell of "Notifications", and
    /// ``Feedzzie/ideaUpdatesCount()`` counts the unread ones: one for each
    /// change of an idea the user sent from this device or voted on that
    /// moved forward (to planned, in progress or shipped), and of an idea
    /// they sent that was closed or found unlikely to build, with the idea's
    /// own status.
    ///
    /// The device keeps the last status it knows of each of those ideas and
    /// the notifications, read ones for 30 days, in the SDK's
    /// `com.feedzzie.sdk` suite, and nothing new is sent: the board and
    /// ``Feedzzie/ideaUpdatesCount()`` ask the server how the ideas stand
    /// with the same read "My ideas" uses, which carries only their ids.
    ///
    /// ``Visibility/show`` by default; ``Visibility/hide`` leaves the bell
    /// out, makes ``Feedzzie/ideaUpdatesCount()`` answer 0, and adds no
    /// state.
    public var ideaUpdates: Visibility

    /// Creates a configuration.
    ///
    /// A `showBranding` other than the default is the integrator's value, and
    /// `/config` never replaces it. Passing the default counts as not set, so a
    /// `/config` that resolves later sets it; assigned after `/config` resolves,
    /// the default overwrites the server's value (``showBranding``).
    public init(
        emailField: EmailFieldRequirement = .none,
        allowUndoVote: Bool = true,
        statusBadge: Visibility = .show,
        commentSection: Visibility = .hide,
        showBranding: Bool = true,
        boardTitle: String? = nil,
        supportEmail: String? = nil,
        requiresRulesAcceptance: Bool = true,
        ideaUpdates: Visibility = .show
    ) {
        self.emailField = emailField
        self.allowUndoVote = allowUndoVote
        self.statusBadge = statusBadge
        self.commentSection = commentSection
        self.showBranding = showBranding
        self._showBrandingOverridden = !showBranding
        self.boardTitle = boardTitle
        self.supportEmail = supportEmail
        self.requiresRulesAcceptance = requiresRulesAcceptance
        self.ideaUpdates = ideaUpdates
    }

    /// The title the board shows: ``boardTitle`` when it has text, otherwise
    /// the SDK's localized default.
    internal var resolvedBoardTitle: String {
        if let boardTitle, !boardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return boardTitle
        }
        return FZStrings.string("feedzzie.list.title")
    }

    /// ``supportEmail`` without surrounding whitespace, or `nil` when it has no
    /// text: the "Report" action shows only with an address.
    internal var resolvedSupportEmail: String? {
        guard let address = supportEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty
        else { return nil }
        return address
    }

    /// Applies a server-derived default for ``showBranding`` **without** marking
    /// it as an integrator override, and only if the integrator has not already
    /// set it explicitly. Called from the best-effort `/config` fetch kicked off
    /// by ``Feedzzie/configure(apiKey:environment:)``; an explicit integrator
    /// value always wins regardless of when the fetch resolves.
    internal mutating func applyServerDefault(showBranding value: Bool) {
        guard !_showBrandingOverridden else { return }
        self.showBranding = value
        _showBrandingOverridden = false
    }

    /// Email collection policy when submitting ideas/votes.
    public enum EmailFieldRequirement: Sendable, Equatable {
        /// Never ask for an email.
        case none
        /// Show an optional email field.
        case optional
        /// Require an email before submitting.
        case required
    }

    /// Show/hide toggle for optional UI sections.
    public enum Visibility: Sendable, Equatable {
        case show
        case hide
    }
}
