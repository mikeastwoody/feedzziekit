import Foundation
import Security

/// Manages the end-user's anonymous identifier.
///
/// A UUID is generated on first launch and persisted in the **Keychain**
/// (`kSecClassGenericPassword`) — *not* `UserDefaults`. It persists across app
/// relaunches, and may survive a reinstall depending on the iOS version
/// (Keychain reinstall-survival behaviour has changed across releases and is
/// not guaranteed). Keeping it out of `UserDefaults` means deleting the app
/// does not have to reset the person's vote history.
///
/// The id is sent as a body field (POST) or query param (GET votes), never as a
/// header. The type is a `struct` with no mutable state, so it is trivially
/// `Sendable`; all access goes through the synchronous Keychain.
struct AnonymousIdentity: Sendable {
    /// Keychain service, namespacing this SDK's items.
    private let service: String
    /// Keychain account (the single stored item key).
    private let account: String

    /// - Parameters:
    ///   - service: Keychain service name. Defaults to the SDK's namespace.
    ///   - account: Keychain account name for the UUID item.
    init(
        service: String = "com.feedzzie.sdk",
        account: String = "anonymous_id"
    ) {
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
        let status = SecItemDelete(baseQuery() as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    // MARK: - Keychain primitives

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func read() -> String? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let string = String(data: data, encoding: .utf8),
              !string.isEmpty
        else {
            return nil
        }
        return string
    }

    /// Stores `value`. Returns `true` on success, `false` if an item already
    /// existed (duplicate) or the write failed.
    @discardableResult
    private func store(_ value: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        var attributes = baseQuery()
        attributes[kSecValueData as String] = data
        // Available after first unlock, persists across reboots; not synced to
        // iCloud Keychain (per-device anonymous identity).
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        let status = SecItemAdd(attributes as CFDictionary, nil)
        return status == errSecSuccess
    }
}
