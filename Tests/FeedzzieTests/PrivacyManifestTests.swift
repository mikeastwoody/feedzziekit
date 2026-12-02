import XCTest
@testable import Feedzzie

/// The shipped privacy manifest must stay in sync with what the SDK really
/// does: Keychain + `UserDefaults` for local state, a handful of data types sent
/// to the org's own backend, and no tracking.
final class PrivacyManifestTests: XCTestCase {

    private func manifest() throws -> [String: Any] {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
            "PrivacyInfo.xcprivacy must ship in the SDK resource bundle"
        )
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try XCTUnwrap(plist as? [String: Any])
    }

    private func collectedTypes() throws -> [[String: Any]] {
        try XCTUnwrap(try manifest()["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
    }

    func testDoesNotTrack() throws {
        let manifest = try manifest()
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((manifest["NSPrivacyTrackingDomains"] as? [Any])?.count, 0)
    }

    func testDeclaresUserDefaultsWithReasonCA921() throws {
        let apis = try XCTUnwrap(try manifest()["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        XCTAssertEqual(apis.count, 1, "UserDefaults is the only Required Reason API the SDK uses")
        let api = try XCTUnwrap(apis.first)
        XCTAssertEqual(api["NSPrivacyAccessedAPIType"] as? String, "NSPrivacyAccessedAPICategoryUserDefaults")
        XCTAssertEqual(api["NSPrivacyAccessedAPITypeReasons"] as? [String], ["CA92.1"])
    }

    func testCollectedDataTypesAreExactlyWhatTheCodeSends() throws {
        let declared = Set(try collectedTypes().compactMap { $0["NSPrivacyCollectedDataType"] as? String })
        XCTAssertEqual(declared, [
            "NSPrivacyCollectedDataTypeUserID",           // anonymous id (+ identify customID)
            "NSPrivacyCollectedDataTypeProductInteraction", // votes
            "NSPrivacyCollectedDataTypeOtherUserContent", // ideas and comments
            "NSPrivacyCollectedDataTypeEmailAddress",     // submit form + identify
            "NSPrivacyCollectedDataTypeName",             // identify
            "NSPrivacyCollectedDataTypePurchaseHistory",  // updateUser(payment:)
        ])
    }

    /// Everything but the votes is for App Functionality alone.
    func testEveryCollectedTypeIsForAppFunctionalityAndNeverTracks() throws {
        for entry in try collectedTypes() {
            let name = entry["NSPrivacyCollectedDataType"] as? String ?? "?"
            XCTAssertEqual(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool, false, "\(name) must not track")
            guard name != Self.productInteraction else { continue }
            XCTAssertEqual(
                entry["NSPrivacyCollectedDataTypePurposes"] as? [String],
                ["NSPrivacyCollectedDataTypePurposeAppFunctionality"],
                "\(name) is collected for App Functionality only"
            )
        }
    }

    private static let productInteraction = "NSPrivacyCollectedDataTypeProductInteraction"

    /// A vote says what the user did in the app, so it is Product Interaction,
    /// with the purposes the Hazlo app declares for it: the board's own count,
    /// and the signal the team reads from it. Linked and never tracking, like
    /// the rest.
    func testVotesAreDeclaredAsProductInteraction() throws {
        let entry = try XCTUnwrap(
            try collectedTypes().first { $0["NSPrivacyCollectedDataType"] as? String == Self.productInteraction }
        )
        XCTAssertEqual(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool, true)
        XCTAssertEqual(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool, false)
        XCTAssertEqual(entry["NSPrivacyCollectedDataTypePurposes"] as? [String], [
            "NSPrivacyCollectedDataTypePurposeAppFunctionality",
            "NSPrivacyCollectedDataTypePurposeAnalytics",
        ])
    }

    /// The backend keeps every collected value on one user record keyed by the
    /// anonymous id, next to the email, name and the host app's `custom_id`, so
    /// none of them can be declared unlinked.
    func testEveryCollectedTypeIsLinked() throws {
        for entry in try collectedTypes() {
            let name = entry["NSPrivacyCollectedDataType"] as? String ?? "?"
            XCTAssertEqual(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool, true, "\(name) must be declared linked")
        }
    }
}
