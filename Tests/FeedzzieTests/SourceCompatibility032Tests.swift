import XCTest
// A plain import on purpose: this file sees only the public API, as an app does.
import Feedzzie

/// The fallback host is added without breaking code written for 0.3.2. This
/// file compiles only if that code still does.
@MainActor
final class SourceCompatibility032Tests: XCTestCase {

    /// An exhaustive switch over `APIEnvironment`, with no `default`, as 0.3.2
    /// allows: a new case would stop it compiling.
    private func describe(_ environment: Feedzzie.APIEnvironment) -> String {
        switch environment {
        case .production:
            return "production"
        case .custom(let url):
            return url.absoluteString
        }
    }

    func testAnExhaustiveSwitchOverTheEnvironmentStillCompiles() {
        XCTAssertEqual(describe(.production), "production")
        XCTAssertEqual(describe(.custom(URL(string: "https://staging.example.com")!)), "https://staging.example.com")
    }

    func testTheSignaturesOf032StillResolve() {
        let configure: @MainActor (String, Feedzzie.APIEnvironment) throws -> Void =
            Feedzzie.configure(apiKey:environment:)
        let check: (String, Feedzzie.APIEnvironment, URLSession) async -> Bool =
            Feedzzie.isBoardReachable(apiKey:environment:session:)
        _ = configure
        _ = check
        // The new API is additive: the fallback is chosen with a new argument.
        let fallbacks: [Feedzzie.FallbackHost] = [.automatic, .disabled, .custom(URL(string: "https://fallback.example.com")!)]
        XCTAssertEqual(fallbacks.count, 3)
    }

    func testTheCallsOf032StillCompile() async {
        // A key that is not public answers `false` with no request.
        let answered = await Feedzzie.isBoardReachable(apiKey: "not-a-public-key")
        XCTAssertFalse(answered)
        let withEnvironment = await Feedzzie.isBoardReachable(apiKey: "not-a-public-key", environment: .production)
        XCTAssertFalse(withEnvironment)
        XCTAssertThrowsError(try Feedzzie.configure(apiKey: "fz_live_secret"))
        XCTAssertThrowsError(try Feedzzie.configure(apiKey: "fz_live_secret", environment: .production))
    }
}
