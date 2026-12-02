import Foundation

/// Bootstrap configuration returned by `GET /api/widget/config`.
///
/// The public key identifies the project, so no `?org` query is needed.
/// Used to derive the default theme and branding, the board rules the new-idea
/// form shows (``BoardApproval``) and what the board offers an anonymous person
/// (``BoardAnonymousAccess``).
///
/// Decoding never fails on a field: one the server leaves out, sends as `null`
/// or sends as another type takes the value that leaves the SDK as it was.
public struct WidgetConfig: Codable, Sendable, Hashable {
    public let organization: Organization
    public let settings: Settings

    public init(organization: Organization, settings: Settings) {
        self.organization = organization
        self.settings = settings
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        organization = container.value(.organization, or: Organization(name: "", slug: ""))
        settings = container.value(.settings, or: .whenTheServerSaysNothing)
    }

    /// The organization of the project the public key identifies.
    ///
    /// Wire shape: `{ "name": "Acme", "slug": "acme", "logo_url": "… | null" }`.
    public struct Organization: Codable, Sendable, Hashable {
        public let name: String
        public let slug: String
        public let logoURL: String?

        public init(name: String, slug: String, logoURL: String? = nil) {
            self.name = name
            self.slug = slug
            self.logoURL = logoURL
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = container.value(.name, or: "")
            slug = container.value(.slug, or: "")
            logoURL = try? container.decodeIfPresent(String.self, forKey: .logoURL)
        }

        // The decoder uses `.convertFromSnakeCase`, which rewrites the incoming
        // `logo_url` key to `logoUrl` *before* matching. The default synthesized
        // key for `logoURL` is `"logoURL"` (capital acronym), so without this the
        // key never matches and a populated logo silently decodes to `nil`. Pin
        // the key to the post-transform spelling. (Acronym fields are the one
        // trap with `.convertFromSnakeCase`; audit any future `*URL`/`*ID` field.)
        private enum CodingKeys: String, CodingKey {
            case name, slug
            case logoURL = "logoUrl"
        }
    }

    /// Widget behaviour/appearance settings for the project.
    ///
    /// Wire shape:
    /// ```json
    /// {
    ///   "is_enabled": true,
    ///   "primary_color": "#6366f1",
    ///   "position": "bottom-right",
    ///   "button_text": "Feedback",
    ///   "show_branding": true,
    ///   "require_email": false,
    ///   "allow_anonymous_votes": true,
    ///   "allow_anonymous_submissions": true,
    ///   "require_approval": false,
    ///   "require_description": false,
    ///   "branding": { "accent_color": "#hex" }
    /// }
    /// ```
    public struct Settings: Codable, Sendable, Hashable {
        public let isEnabled: Bool
        public let primaryColor: String
        public let position: String
        public let buttonText: String
        public let showBranding: Bool
        public let requireEmail: Bool
        public let allowAnonymousVotes: Bool
        public let allowAnonymousSubmissions: Bool
        /// Free-form branding, opaque to the SDK: the server's is a JSON object
        /// (`{}` by default), which reads as `nil`.
        public let branding: String?
        /// Whether a new idea waits for the team's approval before it is
        /// public (`require_approval`, the project's own setting): the board
        /// rules the new-idea form shows depend on it
        /// (``FeedzzieConfig/requiresRulesAcceptance``). `nil` when the server
        /// sends nothing readable for it, as one that predates the field does.
        /// Internal: it only chooses the SDK's own text.
        let requireApproval: Bool?
        /// Whether a new idea needs a description of at least
        /// ``BoardDescriptionRequirement/minimumLength`` characters
        /// (`require_description`, the project's own setting): the new-idea
        /// form then asks for one (``BoardDescriptionRequirement``). `false`
        /// when the server sends nothing readable for it, as one that predates
        /// the field does. Internal: it only changes the SDK's own form.
        let requireDescription: Bool

        public init(
            isEnabled: Bool,
            primaryColor: String,
            position: String,
            buttonText: String,
            showBranding: Bool,
            requireEmail: Bool,
            allowAnonymousVotes: Bool,
            allowAnonymousSubmissions: Bool,
            branding: String? = nil
        ) {
            self.isEnabled = isEnabled
            self.primaryColor = primaryColor
            self.position = position
            self.buttonText = buttonText
            self.showBranding = showBranding
            self.requireEmail = requireEmail
            self.allowAnonymousVotes = allowAnonymousVotes
            self.allowAnonymousSubmissions = allowAnonymousSubmissions
            self.branding = branding
            requireApproval = nil
            requireDescription = false
        }

        /// What each field takes when the server says nothing of it: the
        /// server's own defaults, which are also what the SDK does on its own
        /// (the same indigo, branding shown, email not required, voting and
        /// sending on).
        static let whenTheServerSaysNothing = Settings(
            isEnabled: true,
            primaryColor: "#6366f1",
            position: "bottom-right",
            buttonText: "Feedback",
            showBranding: true,
            requireEmail: false,
            allowAnonymousVotes: true,
            allowAnonymousSubmissions: true
        )

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let fallback = Settings.whenTheServerSaysNothing
            isEnabled = container.value(.isEnabled, or: fallback.isEnabled)
            primaryColor = container.value(.primaryColor, or: fallback.primaryColor)
            position = container.value(.position, or: fallback.position)
            buttonText = container.value(.buttonText, or: fallback.buttonText)
            showBranding = container.value(.showBranding, or: fallback.showBranding)
            requireEmail = container.value(.requireEmail, or: fallback.requireEmail)
            allowAnonymousVotes = container.value(.allowAnonymousVotes, or: fallback.allowAnonymousVotes)
            allowAnonymousSubmissions = container.value(
                .allowAnonymousSubmissions,
                or: fallback.allowAnonymousSubmissions
            )
            branding = try? container.decodeIfPresent(String.self, forKey: .branding)
            requireApproval = try? container.decodeIfPresent(Bool.self, forKey: .requireApproval)
            requireDescription = container.value(.requireDescription, or: fallback.requireDescription)
        }
    }
}
