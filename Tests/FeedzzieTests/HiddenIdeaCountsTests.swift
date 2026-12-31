import XCTest
@testable import Feedzzie

/// The status tabs' numbers and the board's header count leave out the ideas
/// this device keeps off the board (reported, or by a blocked author), so a
/// tab never reads higher than the rows under it. The server counts every
/// idea, so the board takes the loaded hidden ones off its numbers.
@available(iOS 17, macOS 14, *)
final class HiddenIdeaCountsTests: XCTestCase {

    private var state: MockURLProtocolState!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
    }

    override func tearDown() {
        state.unregister()
        state = nil
        MainActor.assumeIsolated { Feedzzie.config = FeedzzieConfig() }
        super.tearDown()
    }

    /// Five open ideas, one planned, one shipped: seven in all.
    private let page = #"""
    { "ideas": [
        { "id": "o1", "title": "A", "description": null, "status": "open", "vote_count": 1, "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z", "topic": null, "author_ref": "ann" },
        { "id": "o2", "title": "B", "description": null, "status": "open", "vote_count": 1, "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z", "topic": null, "author_ref": "ann" },
        { "id": "o3", "title": "C", "description": null, "status": "open", "vote_count": 1, "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z", "topic": null, "author_ref": "bob" },
        { "id": "o4", "title": "D", "description": null, "status": "open", "vote_count": 1, "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z", "topic": null, "author_ref": "cy" },
        { "id": "o5", "title": "E", "description": null, "status": "open", "vote_count": 1, "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z", "topic": null },
        { "id": "p1", "title": "F", "description": null, "status": "planned", "vote_count": 1, "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z", "topic": null, "author_ref": "ann" },
        { "id": "s1", "title": "G", "description": null, "status": "shipped", "vote_count": 1, "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z", "topic": null, "author_ref": "bob" }
      ],
      "total": 7, "hasMore": false,
      "pagination": { "page": 1, "per_page": 20, "total": 7, "total_pages": 1, "has_more": false },
      "counts": { "all": 7, "open": 5, "planned": 1, "in_progress": 0, "shipped": 1, "closed": 0 } }
    """#

    @MainActor
    private func loadedBoard() async -> (FeedbackListVM, BoardModerationStore) {
        let client = FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: 0
        )
        let moderation = BoardModerationStore(defaults: nil)
        let vm = FeedbackListVM(client: client, anonymousID: "anon-1", moderation: moderation)
        state.enqueue(.json(statusCode: 200, string: page))
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": {} }"#))
        await vm.loadInitial()
        return (vm, moderation)
    }

    private func numbers(_ vm: FeedbackListVM) -> [Int?] {
        MainActor.assumeIsolated { vm.statusTabs.map(\.count) }
    }

    @MainActor
    func testNothingHiddenKeepsTheServersNumbers() async {
        let (vm, _) = await loadedBoard()
        XCTAssertEqual(numbers(vm), [7, 5, 1, 0, 1])
        XCTAssertEqual(vm.ideaCountSubtitle, FZStrings.format("feedzzie.list.ideaCount", 7))
    }

    @MainActor
    func testAReportedIdeaLeavesTheTabAndTheHeader() async throws {
        let (vm, moderation) = await loadedBoard()
        moderation.hide(try XCTUnwrap(vm.ideas.first { $0.id == "o3" }))
        XCTAssertEqual(numbers(vm), [6, 4, 1, 0, 1])
        XCTAssertEqual(vm.ideaCountSubtitle, FZStrings.format("feedzzie.list.ideaCount", 6))
    }

    @MainActor
    func testABlockedAuthorsIdeasLeaveEveryTheyAreCountedIn() async throws {
        let (vm, moderation) = await loadedBoard()
        moderation.blockAuthor(of: try XCTUnwrap(vm.ideas.first { $0.id == "o1" }))
        // "ann" sent two open ideas and the planned one.
        XCTAssertEqual(numbers(vm), [4, 3, 0, 0, 1])
        XCTAssertEqual(vm.ideaCountSubtitle, FZStrings.format("feedzzie.list.ideaCount", 4))
    }

    @MainActor
    func testReportedAndBlockedTogetherAreNotCountedTwice() async throws {
        let (vm, moderation) = await loadedBoard()
        moderation.hide(try XCTUnwrap(vm.ideas.first { $0.id == "o1" }))
        moderation.blockAuthor(of: try XCTUnwrap(vm.ideas.first { $0.id == "o2" }))
        XCTAssertEqual(numbers(vm), [4, 3, 0, 0, 1])
    }

    @MainActor
    func testShowingHiddenIdeasBringsTheNumbersBack() async throws {
        let (vm, moderation) = await loadedBoard()
        moderation.blockAuthor(of: try XCTUnwrap(vm.ideas.first { $0.id == "o3" }))
        XCTAssertEqual(numbers(vm), [5, 4, 1, 0, 0])
        moderation.showHiddenIdeas()
        XCTAssertEqual(numbers(vm), [7, 5, 1, 0, 1])
    }
}
