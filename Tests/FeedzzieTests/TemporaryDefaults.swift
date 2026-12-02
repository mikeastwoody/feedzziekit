import Foundation
import XCTest
@testable import Feedzzie

// The suites the tests write, kept out of the person's preferences.
//
// CFPreferences keeps a suite opened by name in the account's
// `~/Library/Preferences/<name>.plist`, whatever `HOME` says, and
// `removePersistentDomain(forName:)` empties that file but leaves it there, so
// every run of the tests used to add files to the preferences of whoever ran
// them, the CI runner's account too. A suite named by an absolute path is kept
// at that path instead: each suite here lives in a temporary folder of its own,
// removed with its folder.

extension XCTestCase {
    /// The name of a new, empty suite for this test alone, in a temporary
    /// folder and never in `~/Library/Preferences`. `UserDefaults(suiteName:)`
    /// with it opens the same suite again (the app's next launch). The suite
    /// and its folder are removed when the test ends, whether it passed or not.
    func temporarySuiteName() -> String {
        let folder = TemporaryDefaults.makeFolder()
        let name = TemporaryDefaults.suite(named: "com.feedzzie.test", in: folder)
        addTeardownBlock { TemporaryDefaults.remove(suite: name, in: folder) }
        return name
    }
}

enum TemporaryDefaults {
    /// A new folder under the temporary directory.
    static func makeFolder() -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("feedzzie-tests-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            preconditionFailure("cannot create \(folder.path): \(error)")
        }
        return folder
    }

    /// The suite name that keeps `name` in `folder`: its absolute path.
    static func suite(named name: String, in folder: URL) -> String {
        folder.appendingPathComponent(name).path
    }

    /// Empties the suite and removes its folder, file included.
    static func remove(suite name: String, in folder: URL) {
        UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: folder)
    }
}

/// The SDK's own suite (`com.feedzzie.sdk`) for the whole run, in a temporary
/// folder: ``SubscriptionStore/suiteFolder``.
///
/// The stores the SDK's views use (`.shared`) and `Feedzzie.configure` open
/// that suite once and keep it for the life of the process, so it cannot be
/// one test's: it is set when the test bundle loads, before any test runs
/// (`FeedzzieTestsDidLoad`), and removed when the test bundle finishes, whether
/// the tests passed or not.
enum TemporarySDKSuite {
    /// What ``SubscriptionStore/suiteFolder`` held before the tests set it.
    /// `nil`, as in every app: the SDK opens its suite by name.
    nonisolated(unsafe) private(set) static var folderBeforeTheTests: URL?

    fileprivate static func install() {
        folderBeforeTheTests = SubscriptionStore.suiteFolder
        let folder = TemporaryDefaults.makeFolder()
        SubscriptionStore.suiteFolder = folder
        XCTestObservationCenter.shared.addTestObserver(Remover(folder: folder))
    }

    private final class Remover: NSObject, XCTestObservation {
        let folder: URL

        init(folder: URL) {
            self.folder = folder
        }

        func testBundleDidFinish(_ testBundle: Bundle) {
            TemporaryDefaults.remove(suite: SubscriptionStore.suiteName(in: folder), in: folder)
        }
    }
}

/// Called once, by the `FeedzzieTestsHook` target, when the test bundle loads:
/// before XCTest asks any class for its tests, so a run of a few classes
/// (`-only-testing`) opens no suite in `~/Library/Preferences` either.
@_cdecl("FeedzzieTestsDidLoad")
func feedzzieTestsDidLoad() {
    TemporarySDKSuite.install()
}

final class SDKSuiteHookTests: XCTestCase {
    func testTheSDKSuiteOfTheRunIsInATemporaryFolder() throws {
        XCTAssertNil(TemporarySDKSuite.folderBeforeTheTests, "an app opens the suite by its name")
        let folder = try XCTUnwrap(SubscriptionStore.suiteFolder)
        XCTAssertTrue(folder.path.hasPrefix(FileManager.default.temporaryDirectory.path), folder.path)
        let key = "com.feedzzie.test.\(UUID().uuidString)"
        let suite = SubscriptionStore.defaultSuite()
        defer { suite.removeObject(forKey: key) }

        suite.set(true, forKey: key)
        suite.synchronize()

        let file = folder.appendingPathComponent("com.feedzzie.sdk.plist")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), file.path)
    }

    func testATestsSuiteIsInItsTemporaryFolder() {
        let name = temporarySuiteName()
        let suite = UserDefaults(suiteName: name)!

        suite.set(true, forKey: "com.feedzzie.test.key")
        suite.synchronize()

        XCTAssertTrue(name.hasPrefix(FileManager.default.temporaryDirectory.path), name)
        XCTAssertTrue(FileManager.default.fileExists(atPath: name + ".plist"), name)
    }
}
