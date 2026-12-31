import XCTest
import Security
@testable import Feedzzie

// MARK: - Keychain environment check

/// Returns the Security framework status when we attempt a minimal Keychain
/// write, so Keychain tests can gate on host availability.
private func keychainAvailabilityStatus() -> OSStatus {
    let service = "com.feedzzie.test.availability-probe"
    let account = "probe"
    let data = Data("probe".utf8)

    // Clean up any pre-existing item first.
    var deleteQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: account,
    ]
    #if os(macOS)
    // The SDK stores in the data-protection keychain, which an unsigned test
    // host cannot reach (-34018): the real-Keychain tests then skip, and the
    // fake-driven ones below cover the same behavior.
    deleteQuery[kSecUseDataProtectionKeychain as String] = true
    #endif
    SecItemDelete(deleteQuery as CFDictionary)

    var addQuery = deleteQuery
    addQuery[kSecValueData as String] = data
    addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

    let status = SecItemAdd(addQuery as CFDictionary, nil)
    // Clean up probe regardless of outcome.
    SecItemDelete(deleteQuery as CFDictionary)
    return status
}

// MARK: - Tests

final class AnonymousIdentityTests: XCTestCase {

    // Each test uses its own unique service + account so tests are isolated and
    // never cross-contaminate the real production Keychain namespace.
    private var service: String!
    private var account: String!
    private var identity: AnonymousIdentity!

    // Cached once per test class run. XCTest runs test methods serially on one
    // thread, so no synchronisation is needed; nonisolated(unsafe) tells Swift 6
    // we are taking responsibility for that invariant.
    private nonisolated(unsafe) static var _keychainAvailable: Bool?
    private nonisolated(unsafe) static var _keychainStatus: OSStatus = errSecSuccess

    private var keychainAvailable: Bool {
        if let cached = Self._keychainAvailable { return cached }
        let status = keychainAvailabilityStatus()
        let available = (status == errSecSuccess || status == errSecDuplicateItem)
        Self._keychainAvailable = available
        Self._keychainStatus = status
        return available
    }

    override func setUp() {
        super.setUp()
        let tag = UUID().uuidString
        service = "com.feedzzie.test.\(tag)"
        account = "anon-id-\(tag)"
        identity = AnonymousIdentity(service: service, account: account)
    }

    override func tearDown() {
        identity.reset()
        identity = nil
        service = nil
        account = nil
        super.tearDown()
    }

    // MARK: - Persistence contract

    func testCurrentIDReturnsSameValueOnRepeatedCalls() throws {
        guard keychainAvailable else {
            throw XCTSkip("Keychain unavailable in this host environment (status \(Self._keychainStatus))")
        }

        let first = identity.currentID()
        let second = identity.currentID()
        XCTAssertEqual(first, second, "Repeated calls must return the same id — it should be persisted")
    }

    func testCurrentIDIsAValidUUID() throws {
        guard keychainAvailable else {
            throw XCTSkip("Keychain unavailable in this host environment (status \(Self._keychainStatus))")
        }

        let id = identity.currentID()
        XCTAssertNotNil(UUID(uuidString: id), "Anonymous id must be a valid UUID string")
    }

    func testResetCausesNewIDToBeGenerated() throws {
        guard keychainAvailable else {
            throw XCTSkip("Keychain unavailable in this host environment (status \(Self._keychainStatus))")
        }

        let before = identity.currentID()
        identity.reset()
        let after = identity.currentID()
        XCTAssertNotEqual(before, after, "After reset() a new UUID must be generated")
    }

    func testSeparateInstancesWithSameServiceAndAccountShareID() throws {
        guard keychainAvailable else {
            throw XCTSkip("Keychain unavailable in this host environment (status \(Self._keychainStatus))")
        }

        let first = identity.currentID()
        // A second instance using the same service/account (simulates app re-launch).
        let sameIdentity = AnonymousIdentity(service: service, account: account)
        let second = sameIdentity.currentID()
        XCTAssertEqual(first, second, "Two instances sharing the same Keychain item must return the same id")
    }

    func testDifferentAccountsProduceDifferentIDs() throws {
        guard keychainAvailable else {
            throw XCTSkip("Keychain unavailable in this host environment (status \(Self._keychainStatus))")
        }

        let tag2 = UUID().uuidString
        let other = AnonymousIdentity(service: service, account: "other-\(tag2)")
        defer { other.reset() }

        let id1 = identity.currentID()
        let id2 = other.currentID()
        XCTAssertNotEqual(id1, id2, "Different Keychain accounts must produce independent ids")
    }

    // MARK: - Non-Keychain contract (always runs regardless of host environment)

    func testCurrentIDNeverStoresInUserDefaults() {
        // Record every key in UserDefaults.standard before calling currentID().
        let keysBefore = Set(UserDefaults.standard.dictionaryRepresentation().keys)
        _ = identity.currentID()
        let keysAfter = Set(UserDefaults.standard.dictionaryRepresentation().keys)

        // No new key should have been added that contains our service or account name.
        let newKeys = keysAfter.subtracting(keysBefore)
        let sdkKeys = newKeys.filter {
            $0.contains("feedzzie") || $0.contains(service ?? "") || $0.contains(account ?? "")
        }
        XCTAssertTrue(sdkKeys.isEmpty,
            "AnonymousIdentity must not write to UserDefaults; found unexpected keys: \(sdkKeys)")
    }

    // MARK: - reset() contract (needs the Keychain, skips without it)

    func testResetReturnsTrueWhenItemExists() throws {
        guard keychainAvailable else {
            throw XCTSkip("Keychain unavailable in this host environment (status \(Self._keychainStatus))")
        }

        _ = identity.currentID()
        let result = identity.reset()
        XCTAssertTrue(result, "reset() should return true after successfully deleting an existing item")
    }

    func testResetReturnsTrueWhenNoItemExists() throws {
        // Without Keychain access every SecItem call fails (-34018 on the iOS
        // Simulator, whose hostless test bundle has no Keychain entitlement),
        // and reset() rightly reports that it could not delete: only a
        // Keychain that answers can tell "nothing stored" apart.
        guard keychainAvailable else {
            throw XCTSkip("Keychain unavailable in this host environment (status \(Self._keychainStatus))")
        }

        // reset() on a fresh identity (nothing stored yet) must still succeed.
        let result = identity.reset()
        XCTAssertTrue(result, "reset() should return true even when no item was stored")
    }
}

#if os(macOS)
/// The macOS keychain choice, driven through a stand-in for the Keychain so it
/// needs no signed host and touches no real keychain. Intent: the id lives in
/// the data-protection keychain (no password prompt), survives unsigned builds
/// (-34018) without failing, and moves over from the login keychain.
final class AnonymousIdentityMacKeychainTests: XCTestCase {

    /// An in-memory pair of keychains. `entitled` false answers every
    /// data-protection call with -34018, as an ad hoc build gets.
    private final class FakeKeychains: @unchecked Sendable {
        var entitled = true
        var dataProtection: String?
        var login: String?
        var loginDeletes = 0

        private func isProtected(_ q: CFDictionary) -> Bool {
            (q as? [String: Any])?[kSecUseDataProtectionKeychain as String] as? Bool == true
        }

        var keychain: AnonymousIdentity.Keychain {
            .init(
                add: { [self] q in
                    let attrs = q as! [String: Any]
                    let value = String(data: attrs[kSecValueData as String] as! Data, encoding: .utf8)
                    if isProtected(q) {
                        guard entitled else { return errSecMissingEntitlement }
                        if dataProtection != nil { return errSecDuplicateItem }
                        dataProtection = value
                    } else {
                        if login != nil { return errSecDuplicateItem }
                        login = value
                    }
                    return errSecSuccess
                },
                copy: { [self] q in
                    if isProtected(q) && !entitled { return (errSecMissingEntitlement, nil) }
                    let value = isProtected(q) ? dataProtection : login
                    guard let value else { return (errSecItemNotFound, nil) }
                    return (errSecSuccess, Data(value.utf8) as CFData)
                },
                delete: { [self] q in
                    if isProtected(q) {
                        guard entitled else { return errSecMissingEntitlement }
                        defer { dataProtection = nil }
                        return dataProtection == nil ? errSecItemNotFound : errSecSuccess
                    }
                    loginDeletes += 1
                    defer { login = nil }
                    return login == nil ? errSecItemNotFound : errSecSuccess
                }
            )
        }
    }

    private let fake = FakeKeychains()
    private var identity: AnonymousIdentity { AnonymousIdentity(keychain: fake.keychain) }

    func testNewIDIsStoredInTheDataProtectionKeychainOnly() {
        let id = identity.currentID()
        XCTAssertEqual(fake.dataProtection, id)
        XCTAssertNil(fake.login, "A new id must never touch the login keychain")
        XCTAssertEqual(identity.currentID(), id)
    }

    func testLoginKeychainIDMovesToDataProtectionKeychain() {
        let old = "6F0C4C5E-0000-4000-8000-000000000001"
        fake.login = old

        XCTAssertEqual(identity.currentID(), old, "The person keeps the id they had")
        XCTAssertEqual(fake.dataProtection, old)
        XCTAssertNil(fake.login, "The login keychain item is removed once moved")
    }

    func testDataProtectionIDWinsAndLoginKeychainIsNotAsked() {
        fake.dataProtection = "11111111-0000-4000-8000-000000000002"
        fake.login = "22222222-0000-4000-8000-000000000003"

        XCTAssertEqual(identity.currentID(), "11111111-0000-4000-8000-000000000002")
        XCTAssertEqual(fake.loginDeletes, 0)
    }

    func testMissingEntitlementFallsBackToAFreshIDPerCallWithoutFailing() {
        fake.entitled = false
        fake.login = "33333333-0000-4000-8000-000000000004"

        let first = identity.currentID()
        let second = identity.currentID()
        XCTAssertNotNil(UUID(uuidString: first))
        XCTAssertNotEqual(first, second, "Nothing persists, as with no Keychain at all")
        XCTAssertEqual(fake.login, "33333333-0000-4000-8000-000000000004",
                       "The login keychain is neither read nor changed without the entitlement")
        XCTAssertTrue(identity.reset(), "reset() succeeds without the entitlement")
    }

    func testResetClearsBothKeychains() {
        fake.dataProtection = "44444444-0000-4000-8000-000000000005"
        fake.login = "55555555-0000-4000-8000-000000000006"

        XCTAssertTrue(identity.reset())
        XCTAssertNil(fake.dataProtection)
        XCTAssertNil(fake.login)
    }
}
#endif
