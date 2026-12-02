import XCTest
@testable import Feedzzie

/// Every request says which release of the SDK sent it, in
/// `X-Feedzzie-SDK-Version`, with one constant that the newest version
/// section of `CHANGELOG.md` names, and nothing about the person or the app.
final class SDKVersionHeaderTests: XCTestCase {

    private var state: MockURLProtocolState!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
    }

    override func tearDown() {
        state.unregister()
        state = nil
        super.tearDown()
    }

    private func makeClient(bundleId: String? = "com.test.FeedzzieTests") -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_testkey",
            bundleId: bundleId,
            configuration: state.makeConfiguration(),
            maxRetries: 0
        )
    }

    /// The repository's root, two folders above this file.
    private static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// The version of the newest `## [x.y.z]` section of `CHANGELOG.md`,
    /// past `## [Unreleased]`.
    private static func newestChangelogVersion() throws -> String {
        let changelog = try String(
            contentsOf: repositoryRoot.appendingPathComponent("CHANGELOG.md"),
            encoding: .utf8
        )
        let pattern = try NSRegularExpression(pattern: #"^## \[(\d+\.\d+\.\d+)\]"#, options: .anchorsMatchLines)
        let range = NSRange(changelog.startIndex..., in: changelog)
        let match = try XCTUnwrap(pattern.firstMatch(in: changelog, range: range), "CHANGELOG.md has no version section")
        return try String(changelog[XCTUnwrap(Range(match.range(at: 1), in: changelog))])
    }

    // MARK: - The constant

    func testTheVersionIsTheNewestChangelogSection() throws {
        XCTAssertEqual(FZSDKVersion.current, try Self.newestChangelogVersion())
    }

    /// Three numbers and nothing else: no name, id or device in it.
    func testTheVersionIsOnlyANumber() {
        XCTAssertNotNil(
            FZSDKVersion.current.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression),
            FZSDKVersion.current
        )
        XCTAssertEqual(FZSDKVersion.header, "X-Feedzzie-SDK-Version")
    }

    // MARK: - On the wire

    func testAReadCarriesTheVersion() async throws {
        state.enqueue(.json(statusCode: 200, string: #"{"ideas":[],"hasMore":false}"#))
        _ = try await makeClient().ideas(page: 1, perPage: 20)

        let request = try XCTUnwrap(state.capturedRequests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Feedzzie-SDK-Version"), FZSDKVersion.current)
    }

    func testAWriteCarriesTheVersion() async throws {
        state.enqueue(.json(statusCode: 201, string: #"{"success":true,"vote_count":1}"#))
        _ = try? await makeClient().vote(ideaId: "idea-1", anonymousId: "anon-1", email: nil)

        let request = try XCTUnwrap(state.capturedRequests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Feedzzie-SDK-Version"), FZSDKVersion.current)
    }

    /// The same value whatever app sends it: it is the SDK's version, not the
    /// app's.
    func testTheVersionDoesNotDependOnTheApp() async throws {
        state.enqueue(.json(statusCode: 200, string: #"{"ideas":[],"hasMore":false}"#))
        state.enqueue(.json(statusCode: 200, string: #"{"ideas":[],"hasMore":false}"#))
        _ = try await makeClient(bundleId: "com.example.one").ideas(page: 1, perPage: 20)
        _ = try await makeClient(bundleId: nil).ideas(page: 1, perPage: 20)

        let versions = state.capturedRequests.map { $0.value(forHTTPHeaderField: "X-Feedzzie-SDK-Version") }
        XCTAssertEqual(versions, [FZSDKVersion.current, FZSDKVersion.current])
    }
}
