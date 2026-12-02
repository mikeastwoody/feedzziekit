import SwiftUI
import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.1.4: "Block author" hides every idea of whoever sent one, on
/// this device. It needs the server's opaque ``Idea/authorRef``: without it
/// (an older server) the action does not show and nothing changes. It never
/// shows on the ideas this device sent, works on the team's ideas too, and
/// "Show hidden ideas" undoes it. Tested with simulated data: the server that
/// sends `author_ref` is not deployed yet.
@available(iOS 17, macOS 14, *)
final class BlockAuthorTests: XCTestCase {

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

    private func idea(_ id: String, authorRef: String?) -> Idea {
        Idea(id: id, title: "Idea \(id)", status: .open, voteCount: 1, commentCount: 0, createdAt: .now, authorRef: authorRef)
    }

    // MARK: - The data

    func testAnIdeaDecodesItsAuthorRef() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601

        let withRef = try decoder.decode(Idea.self, from: Data(#"""
        { "id": "i1", "title": "Dark mode", "description": null, "status": "open", "vote_count": 2,
          "comment_count": 0, "created_at": "2026-10-26T10:00:00Z", "topic": null,
          "author_ref": "6b1f1c0e-2f7a-4f35-9a0c-3d5e8f1a2b4c" }
        """#.utf8))
        XCTAssertEqual(withRef.authorRef, "6b1f1c0e-2f7a-4f35-9a0c-3d5e8f1a2b4c")

        let olderServer = try decoder.decode(Idea.self, from: Data(#"""
        { "id": "i2", "title": "Widgets", "description": null, "status": "open", "vote_count": 1,
          "comment_count": 0, "created_at": "2026-10-26T10:00:00Z", "topic": null }
        """#.utf8))
        XCTAssertNil(olderServer.authorRef)
    }

    // MARK: - When it shows

    @MainActor
    func testWithoutAnAuthorRefThereIsNoBlock() {
        let store = BoardModerationStore(defaults: nil)
        XCTAssertFalse(store.canBlockAuthor(of: idea("i1", authorRef: nil)))
        XCTAssertFalse(store.canBlockAuthor(of: idea("i2", authorRef: "")))
        XCTAssertFalse(FZIdeaActionsMenu.actions(for: idea("i1", authorRef: nil), config: FeedzzieConfig(), moderation: store).contains(.block))
    }

    @MainActor
    func testWithAnAuthorRefTheDetailOffersBlock() {
        let store = BoardModerationStore(defaults: nil)
        let blockable = idea("i1", authorRef: "author-a")
        XCTAssertTrue(store.canBlockAuthor(of: blockable))
        XCTAssertEqual(FZIdeaActionsMenu.actions(for: blockable, config: FeedzzieConfig(), moderation: store), [.block])
    }

    @MainActor
    func testTheDevicesOwnIdeasDoNotOfferBlock() {
        let store = BoardModerationStore(defaults: nil)
        let own = idea("mine", authorRef: "author-me")
        store.markOwn(own.id)
        XCTAssertFalse(store.canBlockAuthor(of: own))
        XCTAssertEqual(FZIdeaActionsMenu.actions(for: own, config: FeedzzieConfig(), moderation: store), [])

        store.blockAuthor(of: own)
        XCTAssertTrue(store.blockedAuthorRefs.isEmpty, "blocking one's own idea does nothing")
    }

    /// FeedzzieKit 0.2.0: "Report" and "Block author" are in the detail bar's
    /// "…" menu. An idea with neither a support address nor an author
    /// reference (an older server, no "Report") gets no menu; with only the
    /// address, "Report" shows alone; with both, "Report" then "Block author".
    @MainActor
    func testTheDetailsMenuOffersOnlyWhatApplies() {
        let store = BoardModerationStore(defaults: nil)
        let olderServer = idea("i1", authorRef: nil)
        let withAddress = FeedzzieConfig(supportEmail: "soporte@hazlo.app")
        XCTAssertEqual(FZIdeaActionsMenu.actions(for: olderServer, config: FeedzzieConfig(), moderation: store), [])
        XCTAssertEqual(FZIdeaActionsMenu.actions(for: olderServer, config: withAddress, moderation: store), [.report])
        XCTAssertEqual(
            FZIdeaActionsMenu.actions(for: idea("i2", authorRef: "author-a"), config: withAddress, moderation: store),
            [.report, .block]
        )
    }

    // MARK: - Blocking

    /// Blocking hides every idea of that author, the team's included, and
    /// nobody else's.
    @MainActor
    func testBlockingHidesEveryIdeaOfThatAuthorOnly() {
        let store = BoardModerationStore(defaults: nil)
        let first = idea("a1", authorRef: "author-a")
        let second = idea("a2", authorRef: "author-a")
        let other = idea("b1", authorRef: "author-b")
        let team = idea("t1", authorRef: "member-ref")
        let olderServer = idea("n1", authorRef: nil)
        let board = [first, other, second, team, olderServer]

        store.blockAuthor(of: first)
        XCTAssertEqual(store.blockedAuthorRefs, ["author-a"])
        XCTAssertEqual(store.visible(board).map(\.id), ["b1", "t1", "n1"])

        store.blockAuthor(of: team)
        XCTAssertEqual(store.visible(board).map(\.id), ["b1", "n1"], "the team's ideas can be blocked too")
    }

    @MainActor
    func testBlockedAuthorsAreKeptOnTheDevice() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: temporarySuiteName()))

        let store = BoardModerationStore(defaults: defaults)
        store.markOwn("mine")
        store.blockAuthor(of: idea("a1", authorRef: "author-a"))

        let reopened = BoardModerationStore(defaults: defaults)
        XCTAssertEqual(reopened.blockedAuthorRefs, ["author-a"])
        XCTAssertEqual(reopened.ownIdeaIDs, ["mine"])
        XCTAssertFalse(reopened.isVisible(idea("a9", authorRef: "author-a")))
        XCTAssertEqual(defaults.stringArray(forKey: "com.feedzzie.sdk.blockedAuthorRefs"), ["author-a"], "in the SDK's own key")
        XCTAssertEqual(defaults.stringArray(forKey: "com.feedzzie.sdk.ownIdeaIDs"), ["mine"], "in the SDK's own key")
    }

    // MARK: - Undo

    /// "Show hidden ideas" is offered while something is reported or blocked,
    /// and empties both lists.
    @MainActor
    func testShowHiddenIdeasUndoesReportsAndBlocks() {
        let store = BoardModerationStore(defaults: nil)
        let reported = idea("r1", authorRef: "author-r")
        let blocked = idea("b1", authorRef: "author-b")
        XCTAssertFalse(store.hasHiddenIdeas, "nothing hidden: no Show hidden ideas")

        store.hide(reported)
        XCTAssertTrue(store.hasHiddenIdeas)
        store.blockAuthor(of: blocked)
        XCTAssertEqual(store.visible([reported, blocked]), [])

        store.showHiddenIdeas()
        XCTAssertFalse(store.hasHiddenIdeas)
        XCTAssertTrue(store.hiddenIdeaIDs.isEmpty)
        XCTAssertTrue(store.blockedAuthorRefs.isEmpty)
        XCTAssertEqual(store.visible([reported, blocked]), [reported, blocked])
    }

    /// The idea whose detail is open keeps its row, the link that presented
    /// the detail, until the detail closes; then it goes.
    @MainActor
    func testTheOpenIdeaKeepsItsRowUntilItsDetailCloses() {
        let store = BoardModerationStore(defaults: nil)
        let open = idea("a1", authorRef: "author-a")
        let sameAuthor = idea("a2", authorRef: "author-a")
        let other = idea("b1", authorRef: "author-b")
        store.blockAuthor(of: open)

        XCTAssertEqual(store.visible([open, sameAuthor, other], keeping: open.id).map(\.id), ["a1", "b1"])
        XCTAssertEqual(store.visible([open, sameAuthor, other], keeping: nil).map(\.id), ["b1"])
    }

    /// With nothing hidden, the board shows exactly what it loaded.
    @MainActor
    func testNothingHiddenLeavesTheBoardAsItWas() {
        let store = BoardModerationStore(defaults: nil)
        let board = [idea("a1", authorRef: "author-a"), idea("n1", authorRef: nil)]
        XCTAssertEqual(store.visible(board), board)
    }

    // MARK: - The board keeps the reference

    /// A vote replaces the idea in the list; the copy keeps its author.
    @MainActor
    func testAVoteKeepsTheAuthorRef() async {
        let client = FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: 0
        )
        let vm = FeedbackListVM(client: client, anonymousID: "anon-1")
        state.enqueue(.json(statusCode: 200, string: #"""
        { "ideas": [ { "id": "idea-1", "title": "Dark mode", "description": null, "status": "open",
            "vote_count": 5, "comment_count": 0, "created_at": "2026-10-26T10:00:00.000Z", "topic": null,
            "author_ref": "author-a" } ],
          "total": 1, "hasMore": false,
          "pagination": { "page": 1, "per_page": 20, "total": 1, "total_pages": 1, "has_more": false } }
        """#))
        await vm.loadInitial()
        XCTAssertEqual(vm.ideas.first?.authorRef, "author-a")

        state.enqueue(.json(statusCode: 201, string: #"{ "vote": { "id": "v1", "idea_id": "idea-1", "anonymous_id": "anon-1" } }"#))
        await vm.toggleVote(vm.ideas[0])

        XCTAssertEqual(vm.ideas.first?.voteCount, 6)
        XCTAssertEqual(vm.ideas.first?.authorRef, "author-a")
    }

    // MARK: - Paging past hidden ideas

    /// A first page whose ideas are all reported or blocked does not leave
    /// the board on "No ideas yet" while more remain: the load goes on to the
    /// next page. A refresh and a filter change load the same way.
    @MainActor
    func testAFirstPageThatIsAllHiddenLoadsTheNext() async {
        let moderation = BoardModerationStore(defaults: nil)
        moderation.hide(idea("r1", authorRef: "author-r"))
        moderation.blockAuthor(of: idea("b0", authorRef: "author-b"))
        let vm = makeVM(moderation: moderation)
        state.enqueue(page([("r1", "author-r"), ("b1", "author-b")], hasMore: true))
        state.enqueue(votes(["r1", "b1"]))
        state.enqueue(page([("v1", "author-v")], hasMore: false))
        state.enqueue(votes(["v1"]))

        await vm.loadInitial()

        XCTAssertEqual(vm.ideas.map(\.id), ["r1", "b1", "v1"])
        XCTAssertEqual(moderation.visible(vm.ideas).map(\.id), ["v1"])
        XCTAssertEqual(requestedPages, [1, 2])
        XCTAssertFalse(vm.hasMore)
        XCTAssertFalse(vm.isLoadingInitial)
        XCTAssertNil(vm.errorMessage)

        state.enqueue(page([("b2", "author-b")], hasMore: true))
        state.enqueue(votes(["b2"]))
        state.enqueue(page([("v2", "author-v")], hasMore: false))
        state.enqueue(votes(["v2"]))

        await vm.setStatusFilter(.open)

        XCTAssertEqual(vm.ideas.map(\.id), ["b2", "v2"])
        XCTAssertEqual(requestedPages, [1, 2, 1, 2])
    }

    /// A page `loadMore` appends whose ideas are all hidden is followed by the
    /// next, until the last idea loaded is one the board shows.
    @MainActor
    func testAnAppendedPageThatIsAllHiddenLoadsTheNext() async {
        let moderation = BoardModerationStore(defaults: nil)
        moderation.blockAuthor(of: idea("b0", authorRef: "author-b"))
        let vm = makeVM(moderation: moderation)
        state.enqueue(page([("v1", "author-v")], hasMore: true))
        state.enqueue(votes(["v1"]))
        await vm.loadInitial()
        XCTAssertEqual(requestedPages, [1], "the first page ends on an idea shown")

        state.enqueue(page([("b1", "author-b"), ("b2", "author-b")], hasMore: true))
        state.enqueue(votes(["b1", "b2"]))
        state.enqueue(page([("v2", "author-v")], hasMore: true))
        state.enqueue(votes(["v2"]))
        await vm.loadMore()

        XCTAssertEqual(vm.ideas.map(\.id), ["v1", "b1", "b2", "v2"])
        XCTAssertEqual(requestedPages, [1, 2, 3], "stops once the last idea loaded shows")
        XCTAssertTrue(vm.hasMore)
        XCTAssertFalse(vm.isLoadingMore)
    }

    /// A block that hides the last ideas shown fetches the ones after them;
    /// without ideas, with the last one shown, or with no more pages, nothing
    /// is fetched.
    @MainActor
    func testHidingTheLastIdeasShownLoadsTheNextPage() async {
        let moderation = BoardModerationStore(defaults: nil)
        let vm = makeVM(moderation: moderation)
        await vm.loadMoreIfLastIdeaIsHidden()
        XCTAssertEqual(state.requestCount, 0, "no ideas: nothing to fetch")

        state.enqueue(page([("v1", "author-v"), ("a1", "author-a")], hasMore: true))
        state.enqueue(votes(["v1", "a1"]))
        await vm.loadInitial()
        await vm.loadMoreIfLastIdeaIsHidden()
        XCTAssertEqual(requestedPages, [1], "the last idea shows: nothing to fetch")

        moderation.blockAuthor(of: vm.ideas[1])
        state.enqueue(page([("a2", "author-a"), ("v2", "author-v")], hasMore: false))
        state.enqueue(votes(["a2", "v2"]))
        await vm.loadMoreIfLastIdeaIsHidden()
        XCTAssertEqual(vm.ideas.map(\.id), ["v1", "a1", "a2", "v2"])
        XCTAssertEqual(requestedPages, [1, 2])

        moderation.blockAuthor(of: vm.ideas[3])
        await vm.loadMoreIfLastIdeaIsHidden()
        XCTAssertEqual(requestedPages, [1, 2], "no more pages: nothing to fetch")
    }

    /// A page that fails while paging past hidden ideas stops it, with the
    /// failure in the board's notice, instead of asking again and again;
    /// loading more (the last row shown appearing again) asks for that page
    /// once more.
    @MainActor
    func testAFailedPageStopsPagingPastHiddenIdeas() async {
        let moderation = BoardModerationStore(defaults: nil)
        moderation.blockAuthor(of: idea("b0", authorRef: "author-b"))
        let vm = makeVM(moderation: moderation)
        state.enqueue(page([("b1", "author-b")], hasMore: true))
        state.enqueue(votes(["b1"]))

        await vm.loadInitial()

        XCTAssertEqual(requestedPages, [1, 2], "page 2 has no response queued: the mock answers 500")
        XCTAssertEqual(vm.ideas.map(\.id), ["b1"])
        XCTAssertTrue(vm.hasMore)
        XCTAssertNotNil(vm.loadErrorMessage)
        XCTAssertNil(vm.errorMessage, "a failed load is no alert")

        state.enqueue(page([("v2", "author-v")], hasMore: false))
        state.enqueue(votes(["v2"]))

        await vm.loadMore()

        XCTAssertEqual(requestedPages, [1, 2, 2], "the failed page is asked for again")
        XCTAssertEqual(vm.ideas.map(\.id), ["b1", "v2"])
        XCTAssertFalse(vm.hasMore)
    }

    // MARK: - Helpers

    @MainActor
    private func makeVM(moderation: BoardModerationStore) -> FeedbackListVM {
        let client = FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: 0
        )
        return FeedbackListVM(client: client, anonymousID: "anon-1", moderation: moderation)
    }

    /// A `GET /api/widget/ideas` page with one idea per `(id, authorRef)`.
    private func page(_ ideas: [(id: String, authorRef: String)], hasMore: Bool) -> MockResponse {
        let items = ideas.map { idea in
            """
            { "id": "\(idea.id)", "title": "Idea \(idea.id)", "description": null, "status": "open", "vote_count": 1, \
            "comment_count": 0, "created_at": "2026-10-26T10:00:00.000Z", "topic": null, "author_ref": "\(idea.authorRef)" }
            """
        }
        return .json(statusCode: 200, string: """
        { "ideas": [\(items.joined(separator: ", "))], "total": \(ideas.count), "hasMore": \(hasMore) }
        """)
    }

    /// A `POST /api/widget/votes/batch` answer: no vote on any of `ids`.
    private func votes(_ ids: [String]) -> MockResponse {
        let entries = ids.map { "\"\($0)\": false" }.joined(separator: ", ")
        return .json(statusCode: 200, string: "{ \"votes\": { \(entries) } }")
    }

    /// The `page` of every `GET /api/widget/ideas` request, in order.
    private var requestedPages: [Int] {
        state.capturedRequests.compactMap { request in
            guard let url = request.url, url.path == "/api/widget/ideas" else { return nil }
            let page = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "page" }?.value
            return page.flatMap { Int($0) }
        }
    }
}
