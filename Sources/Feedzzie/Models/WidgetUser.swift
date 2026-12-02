import Foundation

/// A user profile created/updated by `POST /api/widget/users/identify`.
///
/// The SDK associates the persisted `anonymous_id` with optional identity fields
/// (email, name, custom id) and an optional MRR figure for segmentation. The
/// upsert is an idempotent **sparse merge** server-side: only the fields the SDK
/// sends are updated; omitted fields are left untouched.
///
/// Wire shape (response `{ "user": { … } }`):
/// ```json
/// {
///   "id": "uuid",
///   "anonymous_id": "…",
///   "email": "…|null",
///   "name": "…|null",
///   "custom_id": "…|null",
///   "payment_per_month": 9.99 | null
/// }
/// ```
public struct WidgetUser: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let anonymousId: String
    public let email: String?
    public let name: String?
    public let customId: String?
    /// Monthly recurring revenue attributed to this user, used for segmentation.
    public let paymentPerMonth: Double?

    public init(
        id: String,
        anonymousId: String,
        email: String? = nil,
        name: String? = nil,
        customId: String? = nil,
        paymentPerMonth: Double? = nil
    ) {
        self.id = id
        self.anonymousId = anonymousId
        self.email = email
        self.name = name
        self.customId = customId
        self.paymentPerMonth = paymentPerMonth
    }
}
