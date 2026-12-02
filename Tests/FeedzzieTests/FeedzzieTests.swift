import XCTest
@testable import Feedzzie

/// Placeholder tests that were in the original stub — kept and expanded.
final class FeedzzieTests: XCTestCase {
    func testPublicKeyPrefixIsRejectedForSecretKeys() throws {
        XCTAssertThrowsError(
            try MainActor.assumeIsolated {
                try Feedzzie.configure(apiKey: "fz_live_abc123", environment: .production)
            }
        ) { error in
            XCTAssertEqual(error as? Feedzzie.ConfigurationError, .invalidKeyPrefix)
        }
    }

    func testIdeaStatusDecodesUnknownLeniently() throws {
        let json = Data("\"warp_drive\"".utf8)
        let status = try JSONDecoder().decode(IdeaStatus.self, from: json)
        XCTAssertEqual(status, .unknown("warp_drive"))
    }

    func testPublicKeyWithCorrectPrefixConfigures() throws {
        try MainActor.assumeIsolated {
            try Feedzzie.configure(apiKey: "fz_pub_testkey123", environment: .production)
        }
        // If no throw, configure succeeded.
    }
}
