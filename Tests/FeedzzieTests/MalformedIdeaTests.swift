import XCTest
@testable import Feedzzie

/// One malformed idea never empties the board. Before, the board's page read
/// `ideas` as one strict `[Idea]`: a single idea with a field of another type
/// (`subscribed` sent as a string) or a required field missing failed the
/// whole page, and the board, in every installed app at once, showed no
/// saved copy and said "Failed to decode the server response: …" in English.
///
/// Now every list of ideas read from the server (the board's pages, "My
/// ideas" by ids, the roadmap, the changelog) reads each idea on its own and
/// leaves out only the ones that do not read; the five fields a row can do
/// without read as `nil` when of another type; and a first page that does not
/// read at all, or none of whose ideas reads, is a load with no answer: the
/// saved copy, when there is one, with the SDK's own "The board isn't
/// available right now".
final class MalformedIdeaTests: XCTestCase {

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

    private func makeClient() -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            bundleId: nil,
            session: URLSession(configuration: state.makeConfiguration()),
            pause: { _ in }
        )
    }

    @MainActor
    private func makeVM(copy: BoardCopyStore = BoardCopyStore(defaults: nil)) -> FeedbackListVM {
        FeedbackListVM(client: makeClient(), anonymousID: "anon-1", boardCopy: copy)
    }

    /// One complete idea of `GET /ideas`, every optional field set, with
    /// `changes` over it (`nil` leaves the key out).
    private func idea(_ id: String, votes: Int = 1, _ changes: [String: Any?] = [:]) -> [String: Any] {
        var idea: [String: Any] = [
            "id": id, "title": "Idea \(id)", "description": "About \(id)", "status": "open",
            "vote_count": votes, "comment_count": 2, "created_at": "2026-10-20T10:00:00.000Z",
            "topic": ["name": "UI", "color": "#6366f1"],
            "subscribed": true, "shipped_at": "2026-11-01T10:00:00.000Z",
            "release_note": "Shipped \(id)", "author_ref": "author-\(id)",
        ]
        for (key, value) in changes {
            idea[key] = value
        }
        return idea
    }

    private func body(_ ideas: [Any], hasMore: Bool = false) -> String {
        let object: [String: Any] = [
            "ideas": ideas, "total": ideas.count, "hasMore": hasMore,
            "counts": ["all": ideas.count, "open": ideas.count],
        ]
        return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private func page(_ ideas: [Any], hasMore: Bool = false) -> MockResponse {
        .json(statusCode: 200, string: body(ideas, hasMore: hasMore))
    }

    /// `string` through the client's own decoder, as a response is read.
    private func decode<T: Decodable>(_ type: T.Type, _ string: String) throws -> T {
        try FeedzzieAPIClient.makeDecoder().decode(type, from: Data(string.utf8))
    }

    private let noVotes = MockResponse.json(statusCode: 200, string: #"{ "votes": {} }"#)

    /// Bodies of a first page that does not read at all.
    private let unreadablePages: [(String, String)] = [
        ("not JSON", "<html>Bad gateway</html>"),
        ("no ideas", #"{ "total": 3, "hasMore": false }"#),
        ("ideas null", #"{ "ideas": null }"#),
        ("ideas of another type", #"{ "ideas": "a, b, c" }"#),
        ("an array", #"[{ "id": "a" }]"#),
    ]

    private var unavailable: String { FZStrings.string("feedzzie.list.loadError.unavailable") }

    // MARK: - The board's page

    /// The bug: one idea with `subscribed` sent as a string and one without
    /// its `id`, among valid ideas. The board shows every idea that reads,
    /// the first with no `subscribed`, and no failure.
    @MainActor
    func testABoardPageWithMalformedIdeasShowsTheOthers() async {
        let vm = makeVM()
        state.enqueue(page([
            idea("a", votes: 9),
            idea("b", votes: 5, ["subscribed": "yes"]),
            idea("c", votes: 4, ["id": nil]),
            idea("d", votes: 1),
        ]))
        state.enqueue(noVotes)

        await vm.loadInitial()

        XCTAssertEqual(vm.ideas.map(\.id), ["a", "b", "d"])
        XCTAssertNil(vm.ideas.first { $0.id == "b" }?.subscribed)
        XCTAssertEqual(vm.ideas.first { $0.id == "a" }?.subscribed, true)
        XCTAssertNil(vm.loadErrorMessage)
        XCTAssertNil(vm.errorMessage)
        XCTAssertNil(vm.savedCopyDate)
    }

    /// Each of the five fields a row can do without, of another type: the
    /// idea is shown with that field `nil` and every other field as sent.
    func testEachOptionalFieldOfAnotherTypeReadsAsNil() throws {
        let wrong: [(String, Any)] = [
            ("description", 42),
            ("subscribed", "yes"),
            ("shipped_at", 1_794_000_000),
            ("release_note", ["Shipped"]),
            ("author_ref", 99),
        ]
        for (key, value) in wrong {
            let response = try decode(IdeasResponse.self, body([idea("a", [key: value]), idea("b")]))
            XCTAssertEqual(response.ideas.map(\.id), ["a", "b"], key)
            let a = try XCTUnwrap(response.ideas.first, key)
            XCTAssertEqual(a.description == nil, key == "description", key)
            XCTAssertEqual(a.subscribed == nil, key == "subscribed", key)
            XCTAssertEqual(a.shippedAt == nil, key == "shipped_at", key)
            XCTAssertEqual(a.releaseNote == nil, key == "release_note", key)
            XCTAssertEqual(a.authorRef == nil, key == "author_ref", key)
            XCTAssertEqual(a.title, "Idea a", key)
            XCTAssertEqual(a.voteCount, 1, key)
            XCTAssertEqual(a.topic?.name, "UI", key)
        }
    }

    /// A date that does not parse is not a date either.
    func testAShippedAtThatIsNotADateReadsAsNil() throws {
        let response = try decode(IdeasResponse.self, body([idea("a", ["shipped_at": "last week"])]))
        XCTAssertEqual(response.ideas.map(\.id), ["a"])
        XCTAssertNil(response.ideas.first?.shippedAt)
    }

    /// A required field missing, `null` or of another type leaves out only
    /// its idea; the ones around it stay, in the server's order.
    func testARequiredFieldThatDoesNotReadLeavesOutOnlyItsIdea() throws {
        let broken: [(String, Any?)] = [
            ("id", nil), ("id", NSNull()), ("id", 5),
            ("title", nil), ("title", false),
            ("status", nil), ("status", 3),
            ("created_at", nil), ("created_at", "yesterday"),
        ]
        for (key, value) in broken {
            let response = try decode(IdeasResponse.self, body([idea("a"), idea("b", [key: value]), idea("c")]))
            XCTAssertEqual(response.ideas.map(\.id), ["a", "c"], "\(key) = \(String(describing: value))")
        }
    }

    /// An element of the list that is not an idea at all costs only itself,
    /// and `total` falls back on the ideas that read.
    func testElementsThatAreNotIdeasAreLeftOut() throws {
        let response = try decode(IdeasResponse.self, #"""
        { "ideas": [
            { "id": "a", "title": "A", "status": "open", "created_at": "2026-10-20T10:00:00.000Z" },
            null, "b", 3, [], {},
            { "id": "c", "title": "C", "status": "open", "created_at": "2026-10-20T10:00:00.000Z" }
        ] }
        """#)
        XCTAssertEqual(response.ideas.map(\.id), ["a", "c"])
        XCTAssertEqual(response.total, 2)
    }

    /// The console names the field and what was wrong with it, never a value
    /// the server sent: the date's own text stays out of the message.
    func testTheConsoleNamesTheFieldNeverItsValue() throws {
        let data = try JSONSerialization.data(withJSONObject: idea("a", ["created_at": "Ana's 2026 date"]))
        var failure: (any Error)?
        do {
            _ = try FeedzzieAPIClient.makeDecoder().decode(Idea.self, from: data)
        } catch {
            failure = error
        }
        let message = FZSkippedElement.message(element: "idea", error: try XCTUnwrap(failure))

        XCTAssertTrue(message.contains("createdAt"), message)
        XCTAssertFalse(message.contains("Ana"), message)
        XCTAssertFalse(message.contains("2026"), message)

        let missing = FZSkippedElement.message(element: "idea", error: DecodingError.keyNotFound(
            AnyKey("id"), .init(codingPath: [], debugDescription: "No value associated with key id")
        ))
        XCTAssertTrue(missing.contains("`id` is missing"), missing)
    }

    /// A list none of whose elements reads still reads, as no ideas, and
    /// says how many it left out; an empty list leaves out none.
    func testAListNoneOfWhoseIdeasReadsReadsAsNoIdeas() throws {
        let unreadable: [Any] = [idea("a", ["id": nil]), NSNull(), "b", idea("c", ["created_at": "yesterday"])]
        let response = try decode(IdeasResponse.self, body(unreadable))
        XCTAssertEqual(response.ideas, [])
        XCTAssertEqual(response.ideasLeftOut, 4)
        XCTAssertEqual(try decode(IdeasResponse.self, body([idea("a"), idea("b", ["status": 3])])).ideasLeftOut, 1)
        XCTAssertEqual(try decode(IdeasResponse.self, body([])).ideasLeftOut, 0)

        let entries = try JSONSerialization.data(withJSONObject: ["entries": [idea("a", ["title": nil])]])
        XCTAssertEqual(try FeedzzieAPIClient.makeDecoder().decode(ChangelogResponse.self, from: entries).entries, [])
    }

    /// An element that is not an idea at all (`null`, a string, a number, a
    /// list) is named as "it", never as the list it is in.
    func testTheConsoleNamesAnElementThatIsNotAnIdeaAsIt() throws {
        let list = try decode([String: [FZLossy<Idea>]].self, #"{ "ideas": [null, "b", 3, []] }"#)
        let reasons = try XCTUnwrap(list["ideas"]).map { attempt -> String in
            guard case .failure(let error) = attempt.result else { return "it reads" }
            return FZSkippedElement.message(element: "idea", error: error)
        }
        let expected = ["it is null", "it is of another type", "it is of another type", "it is of another type"]
        XCTAssertEqual(reasons.count, expected.count)
        for (message, reason) in zip(reasons, expected) {
            XCTAssertTrue(message.contains("(\(reason))"), message)
            XCTAssertFalse(message.contains("`ideas`"), message)
        }
    }

    // MARK: - The board's first page does not read

    /// With a saved copy, a first page that does not read shows it, with the
    /// SDK's localized "The board isn't available right now", never "Failed
    /// to decode the server response".
    @MainActor
    func testAFirstPageThatDoesNotReadShowsTheCopyAndSaysTheBoardIsUnavailable() async {
        let copy = BoardCopyStore(defaults: nil)
        let first = makeVM(copy: copy)
        state.enqueue(page([idea("a", votes: 9), idea("b", votes: 5), idea("c", votes: 1)]))
        state.enqueue(noVotes)
        await first.loadInitial()
        XCTAssertNil(first.savedCopyDate)

        for (name, unreadable) in unreadablePages {
            state.reset()
            state.enqueue(.json(statusCode: 200, string: unreadable))
            let vm = makeVM(copy: copy)

            await vm.loadInitial()

            XCTAssertEqual(vm.ideas.map(\.id), ["a", "b", "c"], name)
            XCTAssertNotNil(vm.savedCopyDate, name)
            XCTAssertEqual(vm.loadErrorMessage, unavailable, name)
            XCTAssertFalse(vm.loadErrorMessage?.contains("decode") ?? true, name)
            XCTAssertNil(vm.errorMessage, "\(name): no alert")
            XCTAssertEqual(state.requestCount, 1, "\(name): a page that does not read is not sent again")
        }
    }

    /// With a saved copy, a first page none of whose ideas reads shows the
    /// copy with the same notice, never an empty board, and leaves the copy
    /// as it was: a later load with no answer shows it again.
    @MainActor
    func testAFirstPageNoneOfWhoseIdeasReadsKeepsTheCopy() async {
        let copy = BoardCopyStore(defaults: nil)
        let first = makeVM(copy: copy)
        state.enqueue(page([idea("a", votes: 9), idea("b", votes: 5), idea("c", votes: 1)]))
        state.enqueue(noVotes)
        await first.loadInitial()

        state.reset()
        state.enqueue(page([idea("x", ["id": nil]), idea("y", ["status": 3]), idea("z", ["created_at": "yesterday"])]))
        let vm = makeVM(copy: copy)
        await vm.loadInitial()

        XCTAssertEqual(vm.ideas.map(\.id), ["a", "b", "c"])
        XCTAssertNotNil(vm.savedCopyDate)
        XCTAssertEqual(vm.loadErrorMessage, unavailable)
        XCTAssertNil(vm.errorMessage)

        state.reset()
        state.enqueue(.failure(.timedOut))
        let later = makeVM(copy: copy)
        await later.loadInitial()

        XCTAssertEqual(later.ideas.map(\.id), ["a", "b", "c"])
        XCTAssertNotNil(later.savedCopyDate)
        XCTAssertNotNil(later.loadErrorMessage)
    }

    /// Without a saved copy, it is the board's localized failure state, with
    /// "Try again", never the client's English.
    @MainActor
    func testWithNoCopyAFirstPageThatDoesNotReadSaysTheBoardIsUnavailable() async {
        for (name, unreadable) in unreadablePages {
            state.reset()
            state.enqueue(.json(statusCode: 200, string: unreadable))
            let vm = makeVM()

            await vm.loadInitial()

            XCTAssertTrue(vm.ideas.isEmpty, name)
            XCTAssertNil(vm.savedCopyDate, name)
            XCTAssertEqual(vm.loadErrorMessage, unavailable, name)
            XCTAssertFalse(vm.loadErrorMessage?.hasPrefix("Failed to decode") ?? true, name)
            XCTAssertNil(vm.errorMessage, name)
        }
    }

    /// A next page that does not read keeps the ideas shown, with the same
    /// localized notice.
    @MainActor
    func testANextPageThatDoesNotReadKeepsTheIdeasShown() async {
        let vm = makeVM()
        state.enqueue(page([idea("a", votes: 9), idea("b", votes: 5)], hasMore: true))
        state.enqueue(noVotes)
        await vm.loadInitial()
        XCTAssertEqual(vm.ideas.map(\.id), ["a", "b"])

        state.reset()
        state.enqueue(.json(statusCode: 200, string: #"{ "ideas": "c, d" }"#))
        await vm.loadMore()

        XCTAssertEqual(vm.ideas.map(\.id), ["a", "b"])
        XCTAssertEqual(vm.loadErrorMessage, unavailable)
        XCTAssertNil(vm.savedCopyDate)
        XCTAssertNil(vm.errorMessage)
    }

    /// A next page none of whose ideas reads is skipped: the board keeps
    /// its ideas, says nothing failed, and ends as the server says, with no
    /// request for that page again.
    @MainActor
    func testANextPageNoneOfWhoseIdeasReadsIsSkippedAndTheBoardEnds() async {
        let vm = makeVM()
        state.enqueue(page([idea("a", votes: 9), idea("b", votes: 5)], hasMore: true))
        state.enqueue(noVotes)
        await vm.loadInitial()
        XCTAssertTrue(vm.hasMore)

        state.reset()
        state.enqueue(page([idea("c", votes: 0, ["created_at": "2026-11-15 09:00:00"])], hasMore: false))
        await vm.loadMore()

        XCTAssertEqual(vm.ideas.map(\.id), ["a", "b"])
        XCTAssertFalse(vm.hasMore)
        XCTAssertNil(vm.loadErrorMessage)
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(state.requestCount, 1)

        await vm.loadMore()
        XCTAssertEqual(state.requestCount, 1, "the board has ended: page 2 is not asked for again")
    }

    /// A next page none of whose ideas reads, with more after it, does not
    /// end the board: one `loadMore()` goes on to the page after it.
    @MainActor
    func testANextPageNoneOfWhoseIdeasReadsGoesOnToThePageAfterIt() async {
        let vm = makeVM()
        state.enqueue(page([idea("a", votes: 9), idea("b", votes: 5)], hasMore: true))
        state.enqueue(noVotes)
        await vm.loadInitial()

        state.reset()
        state.enqueue(page([idea("c", ["created_at": "2026-11-15 09:00:00"]), idea("d", ["id": nil])], hasMore: true))
        state.enqueue(page([idea("e", votes: 0)], hasMore: false))
        state.enqueue(noVotes)
        await vm.loadMore()

        XCTAssertEqual(vm.ideas.map(\.id), ["a", "b", "e"])
        XCTAssertFalse(vm.hasMore)
        XCTAssertNil(vm.loadErrorMessage)
        let pages = state.capturedRequests
            .filter { $0.url?.path == "/api/widget/ideas" }
            .compactMap { $0.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
                .queryItems?.first { $0.name == "page" }?.value }
        XCTAssertEqual(pages, ["2", "3"])
    }

    /// A next page whose only idea that reads is already on the board, the
    /// others not reading, adds none and does not end the board either.
    @MainActor
    func testANextPageWithOnlyAShownIdeaThatReadsGoesOnToThePageAfterIt() async {
        let vm = makeVM()
        state.enqueue(page([idea("a", votes: 9), idea("b", votes: 5)], hasMore: true))
        state.enqueue(noVotes)
        await vm.loadInitial()

        state.reset()
        state.enqueue(page([idea("b", votes: 5), idea("c", ["created_at": "2026-11-15 09:00:00"])], hasMore: true))
        state.enqueue(page([idea("e", votes: 0)], hasMore: false))
        state.enqueue(noVotes)
        await vm.loadMore()

        XCTAssertEqual(vm.ideas.map(\.id), ["a", "b", "e"])
        XCTAssertFalse(vm.hasMore)
        XCTAssertNil(vm.loadErrorMessage)
    }

    // MARK: - The other lists of ideas

    /// A batch of "My ideas" whose only public idea does not read asks the
    /// server how its review stands, as for an idea not listed, and the next
    /// batch is asked for.
    @MainActor
    func testAMyIdeasBatchWhoseOnlyPublicIdeaDoesNotReadAsksItsReviewAndGoesOn() async throws {
        let store = SentIdeaStore(defaults: nil)
        let ids = (0..<21).map { "idea-\($0)" }
        for id in ids {
            store.record(Idea(id: id, title: "Idea \(id)", status: .open, voteCount: 0, commentCount: 0,
                              createdAt: Date(timeIntervalSince1970: 1_793_000_000)), pending: true)
        }
        let batches = Array(ids.reversed()).fzBatches(of: FeedzzieAPIClient.maxIdsPerRead)
        XCTAssertEqual(batches.count, 2)
        let broken = batches[0][0]
        let reviews = batches[0].map { id -> String in
            let status = id == broken ? "approved" : "pending"
            return #"{ "id": "\#(id)", "status": "\#(status)" }"#
        }
        state.enqueue(page([idea(broken, ["created_at": "yesterday"])]))
        state.enqueue(.json(statusCode: 200, string: #"{ "ideas": [\#(reviews.joined(separator: ","))] }"#))
        state.enqueue(page([idea(batches[1][0])]))

        let screen = MyIdeasVM(client: makeClient(), store: store)
        await screen.load()

        let paths = state.capturedRequests.map { $0.url?.path ?? "" }
        XCTAssertEqual(paths, ["/api/widget/ideas", "/api/widget/ideas/status", "/api/widget/ideas"])
        let statusQuery = try XCTUnwrap(state.capturedRequests[1].url.flatMap {
            URLComponents(url: $0, resolvingAgainstBaseURL: false)
        }?.queryItems?.first { $0.name == "ids" }?.value)
        XCTAssertEqual(statusQuery.split(separator: ",").map(String.init), batches[0])
        XCTAssertFalse(screen.loadFailed)
        XCTAssertEqual(screen.ideas.first { $0.id == broken }?.review, .published)
        XCTAssertEqual(screen.ideas.first { $0.id == batches[1][0] }?.review, .published)
        XCTAssertEqual(screen.ideas.filter { $0.review == .inReview }.count, 19)
    }

    /// "My ideas" reads its ideas by id the same way: the one that does not
    /// read is left out, the others come back.
    func testMyIdeasByIdsKeepsTheIdeasThatRead() async throws {
        state.enqueue(page([idea("a"), idea("b", ["title": nil]), idea("c", ["author_ref": 7])]))

        let ideas = try await makeClient().ideas(ids: ["a", "b", "c"])

        XCTAssertEqual(ideas.map(\.id), ["a", "c"])
        XCTAssertNil(ideas.last?.authorRef)
    }

    /// The roadmap keeps every column's ideas that read.
    @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
    @MainActor
    func testTheRoadmapKeepsTheIdeasThatRead() async {
        let vm = RoadmapVM(client: makeClient(), anonymousID: "anon-1")
        state.enqueue(page([
            idea("a"), idea("b", ["status": 3]), idea("c", ["status": "in_progress", "subscribed": "no"]),
        ]))

        await vm.load()

        XCTAssertEqual(vm.columns.first { $0.status == .open }?.ideas.map(\.id), ["a"])
        XCTAssertEqual(vm.columns.first { $0.status == .inProgress }?.ideas.map(\.id), ["c"])
        XCTAssertNil(vm.errorMessage)
    }

    /// The changelog's entries read each on their own too.
    func testChangelogEntriesThatDoNotReadAreLeftOut() throws {
        let entries = [idea("a"), idea("b", ["created_at": nil]), idea("c", ["release_note": 1])]
        let data = try JSONSerialization.data(withJSONObject: ["entries": entries])
        let response = try FeedzzieAPIClient.makeDecoder().decode(ChangelogResponse.self, from: data)

        XCTAssertEqual(response.entries.map(\.id), ["a", "c"])
        XCTAssertNil(response.entries.last?.releaseNote)
        XCTAssertEqual(response.entries.first?.releaseNote, "Shipped a")
    }
}

/// A coding key of any name, for building a `DecodingError` by hand.
private struct AnyKey: CodingKey {
    let stringValue: String
    let intValue: Int? = nil

    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}
