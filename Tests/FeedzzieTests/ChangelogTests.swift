import XCTest
@testable import Feedzzie

/// Tests for the changelog ("you asked, we built") feature: the
/// `FeedzzieAPIClient.changelog` endpoint (`GET /api/widget/changelog`) and
/// `ChangelogVM`'s load/empty/error states. Reuses `MockURLProtocol`.

// MARK: - Shared JSON

private enum ChangelogFixtures {
    /// One shipped entry carrying both `shipped_at` and `release_note`.
    static func entry(_ id: String, votes: Int = 5) -> String {
        """
        { "id": "\(id)", "title": "Idea \(id)", "description": null, "status": "shipped",
          "vote_count": \(votes), "comment_count": 0, "created_at": "2026-05-01T10:00:00.000Z",
          "shipped_at": "2026-06-17T10:00:00.000Z", "release_note": "Release note for \(id)", "topic": null }
        """
    }

    static func response(_ entries: [String]) -> String {
        """
        {
          "entries": [ \(entries.joined(separator: ",\n")) ],
          "pagination": { "page": 1, "per_page": 20, "total": \(entries.count), "total_pages": 1, "has_more": false }
        }
        """
    }
}

// MARK: - API client

final class ChangelogAPITests: XCTestCase {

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

    private func makeClient(maxRetries: Int = 0) -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_testkey",
            configuration: state.makeConfiguration(),
            maxRetries: maxRetries
        )
    }

    // Decodes entries with shipped_at → shippedAt and release_note → releaseNote.
    func testChangelogDecodesEntriesWithShippedAtAndReleaseNote() async throws {
        state.enqueue(.json(statusCode: 200, string: ChangelogFixtures.response([
            ChangelogFixtures.entry("a", votes: 42),
        ])))
        let client = makeClient()

        let response = try await client.changelog()

        XCTAssertEqual(response.entries.count, 1)
        let entry = try XCTUnwrap(response.entries.first)
        XCTAssertEqual(entry.id, "a")
        XCTAssertEqual(entry.status, .shipped)
        XCTAssertEqual(entry.voteCount, 42)
        XCTAssertEqual(entry.releaseNote, "Release note for a", "release_note must decode")
        XCTAssertNotNil(entry.shippedAt, "shipped_at must decode to a Date")
    }

    // shipped_at decodes to the expected instant (ISO8601 with fractional seconds).
    func testChangelogShippedAtDecodesToExpectedDate() async throws {
        state.enqueue(.json(statusCode: 200, string: ChangelogFixtures.response([
            ChangelogFixtures.entry("a"),
        ])))
        let client = makeClient()

        let response = try await client.changelog()
        let shipped = try XCTUnwrap(response.entries.first?.shippedAt)
        let expected = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-06-17T10:00:00Z"))
        XCTAssertEqual(shipped.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 1)
    }

    // Hits GET /api/widget/changelog and sends page / per_page query params.
    func testChangelogHitsCorrectPathAndSendsPagination() async throws {
        state.enqueue(.json(statusCode: 200, string: ChangelogFixtures.response([])))
        let client = makeClient()

        _ = try await client.changelog(page: 2, perPage: 10)

        let req = try XCTUnwrap(state.capturedRequests.first)
        XCTAssertEqual(req.url?.path, "/api/widget/changelog")
        XCTAssertEqual(req.httpMethod, "GET")
        let components = try XCTUnwrap(URLComponents(url: req.url!, resolvingAgainstBaseURL: false))
        let items = try XCTUnwrap(components.queryItems)
        XCTAssertEqual(items.first(where: { $0.name == "page" })?.value, "2")
        XCTAssertEqual(items.first(where: { $0.name == "per_page" })?.value, "10")
    }
}

// MARK: - ChangelogVM

@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
final class ChangelogVMTests: XCTestCase {

    private var state: MockURLProtocolState!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
        MainActor.assumeIsolated { Feedzzie.config.closedLoop = .show }
    }

    override func tearDown() {
        state.unregister()
        state = nil
        MainActor.assumeIsolated {
            Feedzzie.config = FeedzzieConfig()
            Feedzzie.reset()
        }
        super.tearDown()
    }

    @MainActor
    private func makeVM(maxRetries: Int = 0) -> ChangelogVM {
        let client = FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: maxRetries
        )
        return ChangelogVM(client: client)
    }

    // load() populates entries from a mock changelog response.
    @MainActor
    func testLoadPopulatesEntries() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: ChangelogFixtures.response([
            ChangelogFixtures.entry("a"),
            ChangelogFixtures.entry("b"),
        ])))

        await vm.load()

        XCTAssertEqual(vm.entries.map(\.id), ["a", "b"])
        XCTAssertFalse(vm.isEmpty)
        XCTAssertNil(vm.errorMessage)
        XCTAssertFalse(vm.isLoading)
    }

    // The shipped metadata the view renders survives the round-trip.
    @MainActor
    func testLoadCarriesReleaseNoteAndShippedAt() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: ChangelogFixtures.response([
            ChangelogFixtures.entry("a"),
        ])))

        await vm.load()

        XCTAssertEqual(vm.entries.first?.releaseNote, "Release note for a")
        XCTAssertNotNil(vm.entries.first?.shippedAt)
    }

    // Empty entries → isEmpty is true.
    @MainActor
    func testEmptyResponseIsEmpty() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: ChangelogFixtures.response([])))

        await vm.load()

        XCTAssertTrue(vm.isEmpty, "no shipped ideas → empty feed")
        XCTAssertTrue(vm.entries.isEmpty)
        XCTAssertNil(vm.errorMessage)
    }

    // A fetch error surfaces errorMessage and leaves the feed empty.
    @MainActor
    func testErrorSurfacesErrorMessage() async {
        let vm = makeVM(maxRetries: 0)
        // 401 is non-retryable → fails fast.
        state.enqueue(.json(statusCode: 401, string: #"{ "error": "bad key" }"#))

        await vm.load()

        XCTAssertNotNil(vm.errorMessage, "a fetch failure must surface an error message")
        XCTAssertTrue(vm.entries.isEmpty, "on error the feed has no entries")
        XCTAssertFalse(vm.isLoading, "loading flag is cleared after the failure")
    }
}
