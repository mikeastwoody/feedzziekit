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
    let deleteQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: account,
    ]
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
