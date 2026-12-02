#if DEBUG
import Foundation

/// Not part of the integration: what QuickStartUITests ask of the app at
/// launch, in Debug builds only.
///
/// - `QUICKSTART_FRESH=1` erases what the SDK keeps, as the guide's step 9
///   does, before `configure`: the test starts as a new install would, with
///   the same anonymous id.
/// - `QUICKSTART_STUB=1` answers every `/api/widget/*` request from the stub
///   of the repository's Example app, `Example/FeedzzieExample/DemoMock.swift`,
///   which this target compiles in Debug only, instead of feedzzie.com. The
///   stub reads its own `FZ_DEMO_*` variables, such as `FZ_DEMO_VOTED` and
///   `FZ_DEMO_STATUS`.
enum TestHooks {
    static func apply() {
        let environment = ProcessInfo.processInfo.environment
        if environment["QUICKSTART_FRESH"] == "1" {
            UserDefaults(suiteName: "com.feedzzie.sdk")?.removePersistentDomain(forName: "com.feedzzie.sdk")
        }
        if environment["QUICKSTART_STUB"] == "1" {
            // Before `Feedzzie.configure`, so the stub answers its first request.
            URLProtocol.registerClass(DemoMockURLProtocol.self)
        }
    }
}
#endif
