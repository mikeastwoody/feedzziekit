import XCTest
@testable import Feedzzie

/// Tests for `RoadmapVM`'s grouping logic and load states. Uses the VM's internal
/// test seam `init(client:anonymousID:perPage:)` with a `MockURLProtocol`-backed
/// client — no live `Feedzzie.runtime` / Keychain.
///
/// Verifies: a mixed-status set buckets into the right columns in the fixed
/// `open → under_consideration → in_progress → shipped` order; closed /
/// unlikely_to_build / unknown are excluded; within-column order is stable
/// (server order preserved); empty result → empty board; a fetch error surfaces
/// an error state without crashing.
@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
final class RoadmapVMTests: XCTestCase {

    private var state: MockURLProtocolState!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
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

    // MARK: - Helpers

    @MainActor
    private func makeVM(maxRetries: Int = 0) -> RoadmapVM {
        let client = FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: maxRetries
        )
        return RoadmapVM(client: client, anonymousID: "anon-1")
    }

    /// Builds one idea object as JSON for the `ideas[]` array.
    private func idea(_ id: String, status: String, votes: Int) -> String {
        """
        { "id": "\(id)", "title": "Idea \(id)", "description": null, "status": "\(status)",
          "vote_count": \(votes), "comment_count": 0,
          "created_at": "2026-06-17T10:00:00.000Z", "topic": null }
        """
    }

    private func ideasResponse(_ ideas: [String]) -> String {
        """
        {
          "ideas": [ \(ideas.joined(separator: ",\n")) ],
          "total": \(ideas.count), "hasMore": false,
          "pagination": { "page": 1, "per_page": 100, "total": \(ideas.count), "total_pages": 1, "has_more": false }
        }
        """
    }

    @MainActor
    private func column(_ vm: RoadmapVM, _ status: IdeaStatus) -> RoadmapVM.Column? {
        vm.columns.first { $0.status == status }
    }

    // MARK: - Grouping

    @MainActor
    func testMixedStatusesBucketIntoCorrectColumns() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: ideasResponse([
            idea("a", status: "open", votes: 1),
            idea("b", status: "under_consideration", votes: 2),
            idea("c", status: "in_progress", votes: 3),
            idea("d", status: "shipped", votes: 4),
            idea("e", status: "open", votes: 5),
        ])))

        await vm.load()

        XCTAssertEqual(column(vm, .open)?.ideas.map(\.id), ["a", "e"])
        XCTAssertEqual(column(vm, .underConsideration)?.ideas.map(\.id), ["b"])
        XCTAssertEqual(column(vm, .inProgress)?.ideas.map(\.id), ["c"])
        XCTAssertEqual(column(vm, .shipped)?.ideas.map(\.id), ["d"])
        XCTAssertNil(vm.errorMessage)
        XCTAssertFalse(vm.isEmpty)
    }

    @MainActor
    func testColumnOrderIsFixed() async {
        let vm = makeVM()
        // Supply ideas out of column order; the board must still be ordered
        // open → under_consideration → in_progress → shipped.
        state.enqueue(.json(statusCode: 200, string: ideasResponse([
            idea("a", status: "shipped", votes: 1),
            idea("b", status: "open", votes: 2),
            idea("c", status: "in_progress", votes: 3),
            idea("d", status: "under_consideration", votes: 4),
        ])))

        await vm.load()

        XCTAssertEqual(
            vm.columns.map(\.status),
            [.open, .underConsideration, .inProgress, .shipped]
        )
    }

    @MainActor
    func testWithinColumnOrderIsStableServerOrder() async {
        let vm = makeVM()
        // Server returns most-voted first; grouping must preserve that order.
        state.enqueue(.json(statusCode: 200, string: ideasResponse([
            idea("hi", status: "open", votes: 99),
            idea("mid", status: "open", votes: 50),
            idea("lo", status: "open", votes: 1),
        ])))

        await vm.load()

        XCTAssertEqual(column(vm, .open)?.ideas.map(\.id), ["hi", "mid", "lo"])
    }

    @MainActor
    func testClosedUnlikelyAndUnknownAreExcluded() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: ideasResponse([
            idea("a", status: "open", votes: 1),
            idea("closed", status: "closed", votes: 9),
            idea("unlikely", status: "unlikely_to_build", votes: 9),
            idea("future", status: "needs_more_info", votes: 9),  // unknown status
        ])))

        await vm.load()

        let boardIDs = vm.columns.flatMap { $0.ideas.map(\.id) }
        XCTAssertEqual(boardIDs, ["a"], "only roadmap-status ideas appear on the board")
        // The board still has exactly the four roadmap columns (no extra columns
        // for closed / unlikely / unknown statuses).
        XCTAssertEqual(vm.columns.count, 4)
        XCTAssertFalse(vm.columns.contains { $0.status == .closed })
        XCTAssertFalse(vm.columns.contains { $0.status == .unlikelyToBuild })
    }

    // MARK: - Empty board

    @MainActor
    func testEmptyResultProducesEmptyBoard() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: ideasResponse([])))

        await vm.load()

        XCTAssertTrue(vm.isEmpty, "no ideas → empty board")
        XCTAssertEqual(vm.columns.count, 4, "all four columns still present, just empty")
        XCTAssertTrue(vm.columns.allSatisfy { $0.ideas.isEmpty })
        XCTAssertNil(vm.errorMessage)
    }

    @MainActor
    func testOnlyExcludedStatusesAlsoCountsAsEmptyBoard() async {
        let vm = makeVM()
        // Every idea is in an excluded status → board is empty even though the
        // fetch returned ideas.
        state.enqueue(.json(statusCode: 200, string: ideasResponse([
            idea("c1", status: "closed", votes: 1),
            idea("u1", status: "unlikely_to_build", votes: 1),
        ])))

        await vm.load()

        XCTAssertTrue(vm.isEmpty)
        XCTAssertNil(vm.errorMessage)
    }

    // MARK: - Error state

    @MainActor
    func testFetchErrorSurfacesErrorState() async {
        let vm = makeVM(maxRetries: 0)
        // 401 is non-retryable → fails fast and must surface an error.
        state.enqueue(.json(statusCode: 401, string: #"{ "error": "bad key" }"#))

        await vm.load()

        XCTAssertNotNil(vm.errorMessage, "a fetch failure must surface an error message")
        XCTAssertTrue(
            vm.columns.allSatisfy { $0.ideas.isEmpty },
            "on error the board has no ideas"
        )
        XCTAssertFalse(vm.isLoading, "loading flag is cleared after the failure")
    }

    @MainActor
    func testReloadReplacesColumnsAndClearsError() async {
        let vm = makeVM(maxRetries: 0)

        // First load fails.
        state.enqueue(.json(statusCode: 500, string: #"{ "error": "boom" }"#))
        await vm.load()
        XCTAssertNotNil(vm.errorMessage)

        // Second load succeeds: error must clear and columns must populate.
        state.enqueue(.json(statusCode: 200, string: ideasResponse([
            idea("a", status: "in_progress", votes: 1),
        ])))
        await vm.load()

        XCTAssertNil(vm.errorMessage, "a successful reload clears the prior error")
        XCTAssertEqual(column(vm, .inProgress)?.ideas.map(\.id), ["a"])
        XCTAssertFalse(vm.isEmpty)
    }

    // MARK: - Pure grouping (no network)

    @MainActor
    func testGroupHelperIsDeterministic() {
        let ideas = [
            Idea(id: "1", title: "t", status: .shipped, voteCount: 0, commentCount: 0, createdAt: .now),
            Idea(id: "2", title: "t", status: .open, voteCount: 0, commentCount: 0, createdAt: .now),
            Idea(id: "3", title: "t", status: .closed, voteCount: 0, commentCount: 0, createdAt: .now),
        ]
        let columns = RoadmapVM.group(ideas)
        XCTAssertEqual(columns.map(\.status), RoadmapVM.columnOrder)
        XCTAssertEqual(columns.flatMap { $0.ideas.map(\.id) }, ["2", "1"])
    }
}
