import Foundation
import Security

/// Manages the end-user's anonymous identifier.
///
/// A UUID is generated on first launch and persisted in the **Keychain**
/// (`kSecClassGenericPassword`) — *not* `UserDefaults`. It persists across app
/// relaunches, and may survive a reinstall depending on the iOS version
/// (Keychain reinstall-survival behaviour has changed across releases and is
/// not guaranteed). Where the item survives, the person's votes are still
/// theirs after they delete the app and install it again.
///
/// The id is sent as a body field (POST) or query param (GET votes), never as a
/// header. The type is a `struct` with no mutable state, so it is trivially
/// `Sendable`; all access goes through the synchronous Keychain.
///
/// On macOS the id lives in the app's **data-protection keychain**
/// (`kSecUseDataProtectionKeychain`), the one iOS always uses, not in the login
/// keychain: the login keychain is a file shared by every app, and reaching an
/// item that an earlier build of the app created makes macOS ask the person
/// for the keychain's password. The data-protection keychain needs the app to
/// be signed with an application identifier. An unsigned or ad hoc build gets
/// `errSecMissingEntitlement` (-34018); then nothing is stored, and each call
/// returns a fresh id, as when there is no Keychain at all. An id already in
/// the login keychain moves to the data-protection keychain on first read, so
/// nobody loses the ideas tied to it.
struct AnonymousIdentity: Sendable {
    /// The three Keychain calls this type makes, so a test can stand in for the
    /// system's (a real Keychain needs a signed host and the person's session).
    struct Keychain: Sendable {
        var add: @Sendable (CFDictionary) -> OSStatus
        var copy: @Sendable (CFDictionary) -> (OSStatus, CFTypeRef?)
        var delete: @Sendable (CFDictionary) -> OSStatus

        static let system = Keychain(
            add: { SecItemAdd($0, nil) },
            copy: {
                var result: CFTypeRef?
                let status = SecItemCopyMatching($0, &result)
                return (status, result)
            },
            delete: { SecItemDelete($0) }
        )
    }

    private let keychain: Keychain
    /// Keychain service, namespacing this SDK's items.
    private let service: String
    /// Keychain account (the single stored item key).
    private let account: String

    /// - Parameters:
    ///   - service: Keychain service name. Defaults to the SDK's namespace.
    ///   - account: Keychain account name for the UUID item.
    init(
        service: String = "com.feedzzie.sdk",
        account: String = "anonymous_id",
        keychain: Keychain = .system
    ) {
        self.keychain = keychain
        self.service = service
        self.account = account
    }

    /// Returns the existing anonymous id, creating and persisting a new UUID on
    /// first use. Synchronous and safe to call from any context.
    func currentID() -> String {
        if let existing = read() {
            return existing
        }
        let newID = UUID().uuidString
        // If a concurrent caller stored one in the meantime, prefer the stored
        // value to keep the id stable.
        if store(newID) == false, let existing = read() {
            return existing
        }
        return newID
    }

    /// Removes the stored id (useful for tests / logout). Returns `true` if an
    /// item was deleted or none existed.
    @discardableResult
    func reset() -> Bool {
        let deleted = { (status: OSStatus) in
            status == errSecSuccess || status == errSecItemNotFound
        }
        #if os(macOS)
        // Both keychains, so a reset never lets an old login-keychain id come
        // back. Without the entitlement nothing was ever stored in the
        // data-protection keychain, so there is nothing to delete there.
        let protected = keychain.delete(protectedQuery() as CFDictionary)
        let legacy = keychain.delete(baseQuery() as CFDictionary)
        return (deleted(protected) || protected == errSecMissingEntitlement) && deleted(legacy)
        #else
        return deleted(keychain.delete(baseQuery() as CFDictionary))
        #endif
    }

    // MARK: - Keychain primitives

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// The query for the keychain this SDK stores in: the data-protection
    /// keychain on macOS, the only keychain elsewhere.
    private func protectedQuery() -> [String: Any] {
        var query = baseQuery()
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    private func readString(_ base: [String: Any]) -> (OSStatus, String?) {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        let (status, result) = keychain.copy(query as CFDictionary)
        guard status == errSecSuccess,
              let data = result as? Data,
              let string = String(data: data, encoding: .utf8),
              !string.isEmpty
        else {
            return (status, nil)
        }
        return (status, string)
    }

    private func read() -> String? {
        #if os(macOS)
        let (status, value) = readString(protectedQuery())
        // Only when the data-protection keychain answered "no such item" is
        // there an id to look for in the login keychain; asking it earlier, or
        // after -34018, would only reach for a keychain the app needs no more.
        if value == nil, status == errSecItemNotFound,
           let legacy = readString(baseQuery()).1 {
            // Read first, delete last: a failed move leaves the id where it was.
            if store(legacy) {
                _ = keychain.delete(baseQuery() as CFDictionary)
            }
            return legacy
        }
        return value
        #else
        return readString(protectedQuery()).1
        #endif
    }

    /// Stores `value`. Returns `true` on success, `false` if an item already
    /// existed (duplicate) or the write failed.
    @discardableResult
    private func store(_ value: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        var attributes = protectedQuery()
        attributes[kSecValueData as String] = data
        // Available after first unlock, persists across reboots; not synced to
        // iCloud Keychain (per-device anonymous identity).
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        let status = keychain.add(attributes as CFDictionary)
        return status == errSecSuccess
    }
}
