import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.3.4: the board never opens blank because the server does not
/// answer. When its first load gets no answer (no connection, a timeout, a
/// 5xx, a 429) and no ideas are on screen, it shows its saved copy: the last
/// first page of "All" by "Most voted", public data only, 20 ideas and
/// 128 KB at most, 30 days at most, of this key and server only, filtered and
/// ordered here for the tab and order chosen. A server that refuses the board
/// (401, 403, 404) forgets it.
final class SavedCopyTests: XCTestCase {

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

    // MARK: - Helpers

    /// The time now for the stores, moved by the tests.
    @MainActor
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_794_000_000)
    }

    /// A suite of this test alone, emptied when it ends.
    private func isolatedSuite() throws -> UserDefaults {
        try XCTUnwrap(UserDefaults(suiteName: temporarySuiteName()))
    }

    private func makeClient(apiKey: String = "fz_pub_test", baseURL: String = "https://feedzzie.test") -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: baseURL)!,
            apiKey: apiKey,
            bundleId: nil,
            session: URLSession(configuration: state.makeConfiguration()),
            pause: { _ in }
        )
    }

    @MainActor
    private func makeVM(
        copy: BoardCopyStore,
        unsent: UnsentWritesStore? = nil,
        client: FeedzzieAPIClient? = nil
    ) -> FeedbackListVM {
        FeedbackListVM(client: client ?? makeClient(), anonymousID: "anon-1", boardCopy: copy, unsent: unsent)
    }

    /// One idea of a page: `id`, its status, votes and day of October.
    private struct Row {
        let id: String
        var status = "open"
        var votes = 1
        var day = 20
    }

    private func page(_ rows: [Row], counts: String? = #"{ "all": 3, "open": 2, "planned": 1 }"#, hasMore: Bool = false) -> MockResponse {
        let list = rows.map { row in
            #"""
            { "id": "\#(row.id)", "title": "Idea \#(row.id)", "description": "About \#(row.id)", "status": "\#(row.status)",
              "vote_count": \#(row.votes), "comment_count": 2, "created_at": "2026-10-\#(row.day)T10:00:00.000Z",
              "topic": { "name": "UI", "color": "#123456" }, "author_ref": "author-\#(row.id)", "subscribed": true }
            """#
        }.joined(separator: ",")
        let countsJSON = counts.map { #", "counts": \#($0)"# } ?? ""
        return .json(statusCode: 200, string: #"""
        { "ideas": [\#(list)], "total": \#(rows.count), "hasMore": \#(hasMore)\#(countsJSON) }
        """#)
    }

    private let rows = [Row(id: "a", votes: 9, day: 10), Row(id: "b", status: "planned", votes: 4, day: 25), Row(id: "c", votes: 4, day: 5)]
    private let noVotes = MockResponse.json(statusCode: 200, string: #"{ "votes": {} }"#)

    /// The board loads `rows` once, which saves the copy, at `clock`'s time.
    @MainActor
    private func loadOnce(into copy: BoardCopyStore) async {
        let vm = makeVM(copy: copy)
        state.enqueue(page(rows))
        state.enqueue(noVotes)
        await vm.loadInitial()
        XCTAssertNil(vm.savedCopyDate, "a load that succeeds shows the server's rows")
        state.reset()
    }

    /// Each kind of failure without a refusal, as the client ends in it: a
    /// read is sent once more after a lost connection or a 5xx, never after a
    /// timeout or a 429 that asks for no wait.
    private let failuresWithNoAnswer: [(String, [MockResponse])] = [
        ("no connection", [.failure(.notConnectedToInternet), .failure(.notConnectedToInternet)]),
        ("lost connection", [.failure(.networkConnectionLost), .failure(.networkConnectionLost)]),
        ("timeout", [.failure(.timedOut)]),
        ("503", [.json(statusCode: 503, string: #"{ "error": "down" }"#), .json(statusCode: 503, string: #"{ "error": "down" }"#)]),
        ("429", [MockResponse(statusCode: 429)]),
    ]

    // MARK: - A first load with no answer

    /// With a copy, a first load that gets no answer shows it: its ideas,
    /// its tabs' numbers and its date, with why the load failed and no alert.
    @MainActor
    func testAFirstLoadWithNoAnswerShowsTheCopy() async {
        let clock = Clock()
        let copy = BoardCopyStore(defaults: nil, now: { clock.now })
        let savedAt = clock.now
        await loadOnce(into: copy)
        clock.now = savedAt.addingTimeInterval(2 * 86_400)

        for (name, failure) in failuresWithNoAnswer {
            state.reset()
            state.enqueueAll(failure)
            let vm = makeVM(copy: copy)
            await vm.loadInitial()

            XCTAssertEqual(vm.ideas.map(\.id), ["a", "c", "b"], name)
            XCTAssertEqual(vm.savedCopyDate, savedAt, name)
            XCTAssertEqual(vm.counts?.all, 3, name)
            XCTAssertEqual(vm.counts?.count(for: .planned), 1, name)
            XCTAssertNotNil(vm.loadErrorMessage, name)
            XCTAssertNil(vm.errorMessage, "\(name): no alert")
            XCTAssertFalse(vm.hasMore, "\(name): no pages past the copy")
            XCTAssertEqual(state.requestCount, failure.count, "\(name): no request past the load")
        }
    }

    /// The rows of the copy carry what the board shows of an idea, never
    /// what this device did with it.
    @MainActor
    func testTheCopyShowsEachIdeaAsTheBoardDoes() async throws {
        let copy = BoardCopyStore(defaults: nil)
        await loadOnce(into: copy)
        state.enqueueAll([.failure(.timedOut)])
        let vm = makeVM(copy: copy)
        await vm.loadInitial()

        let idea = try XCTUnwrap(vm.ideas.first { $0.id == "b" })
        XCTAssertEqual(idea.title, "Idea b")
        XCTAssertEqual(idea.description, "About b")
        XCTAssertEqual(idea.status, .planned)
        XCTAssertEqual(idea.voteCount, 4)
        XCTAssertEqual(idea.commentCount, 2)
        XCTAssertEqual(idea.topic, Topic(name: "UI", color: "#123456"))
        XCTAssertEqual(idea.authorRef, "author-b")
        XCTAssertNil(idea.subscribed, "the follow is not public")
        XCTAssertFalse(vm.hasVoted(idea), "the person's own votes are not kept")
    }

    /// Without a copy, the board says why, in the SDK's words: the
    /// connection for a connection failure, and "The board isn't available
    /// right now" for a 5xx or a 429 (no longer the client's English).
    @MainActor
    func testWithNoCopyTheFirstLoadSaysWhy() async {
        let expected = [
            "no connection": "feedzzie.list.loadError.connection",
            "lost connection": "feedzzie.list.loadError.connection",
            "timeout": "feedzzie.list.loadError.connection",
            "503": "feedzzie.list.loadError.unavailable",
            "429": "feedzzie.list.loadError.unavailable",
        ]
        for (name, failure) in failuresWithNoAnswer {
            state.reset()
            state.enqueueAll(failure)
            let vm = makeVM(copy: BoardCopyStore(defaults: nil))
            await vm.loadInitial()

            XCTAssertTrue(vm.ideas.isEmpty, name)
            XCTAssertNil(vm.savedCopyDate, name)
            XCTAssertEqual(vm.loadErrorMessage, expected[name].map { FZStrings.string($0) }, name)
            XCTAssertNil(vm.errorMessage, name)
        }
    }

    /// A server that refuses the board (a revoked key, a board turned off or
    /// gone) forgets the copy: the board says why and never shows it again.
    @MainActor
    func testARefusalForgetsTheCopy() async {
        for status in [401, 403, 404] {
            let copy = BoardCopyStore(defaults: nil)
            await loadOnce(into: copy)
            XCTAssertNotNil(copy.copy(for: makeClient().boardFingerprint), "\(status)")

            state.enqueue(.json(statusCode: status, string: #"{ "error": "No" }"#))
            let vm = makeVM(copy: copy)
            await vm.loadInitial()

            XCTAssertTrue(vm.ideas.isEmpty, "\(status)")
            XCTAssertNil(vm.savedCopyDate, "\(status)")
            XCTAssertEqual(vm.loadErrorMessage, "No", "\(status)")
            XCTAssertNil(copy.copy(for: makeClient().boardFingerprint), "\(status): forgotten")
        }
    }

    /// A refusal with the copy on screen takes its rows away: the board
    /// shows its failure instead.
    @MainActor
    func testARefusalWithTheCopyOnScreenTakesItAway() async {
        let copy = BoardCopyStore(defaults: nil)
        await loadOnce(into: copy)
        state.enqueue(.failure(.timedOut))
        let vm = makeVM(copy: copy)
        await vm.loadInitial()
        XCTAssertNotNil(vm.savedCopyDate)

        state.enqueue(.json(statusCode: 403, string: #"{ "error": "Board disabled" }"#))
        await vm.retryLoad()

        XCTAssertTrue(vm.ideas.isEmpty)
        XCTAssertNil(vm.savedCopyDate)
        XCTAssertNil(vm.counts)
        XCTAssertEqual(vm.loadErrorMessage, "Board disabled")
    }

    /// "Try again" that succeeds puts the server's rows back.
    @MainActor
    func testALoadThatSucceedsReplacesTheCopy() async {
        let copy = BoardCopyStore(defaults: nil)
        await loadOnce(into: copy)
        state.enqueue(.failure(.timedOut))
        let vm = makeVM(copy: copy)
        await vm.loadInitial()
        XCTAssertNotNil(vm.savedCopyDate)

        state.enqueue(page([Row(id: "z", votes: 50)], counts: #"{ "all": 1, "open": 1 }"#))
        state.enqueue(noVotes)
        await vm.retryLoad()

        XCTAssertNil(vm.savedCopyDate)
        XCTAssertNil(vm.loadErrorMessage)
        XCTAssertEqual(vm.ideas.map(\.id), ["z"])
        XCTAssertEqual(vm.counts?.all, 1)
        XCTAssertEqual(copy.copy(for: makeClient().boardFingerprint)?.ideas.map(\.id), ["z"], "the new copy")
    }

    /// A reload that fails with the server's rows on screen keeps them with
    /// the usual notice: the copy never replaces rows that loaded.
    @MainActor
    func testAFailedReloadWithRowsOnScreenKeepsThem() async {
        let copy = BoardCopyStore(defaults: nil)
        let vm = makeVM(copy: copy)
        state.enqueue(page(rows))
        state.enqueue(noVotes)
        await vm.loadInitial()
        let ideas = vm.ideas
        XCTAssertNotNil(copy.copy(for: makeClient().boardFingerprint), "a copy is there to show")

        state.enqueue(.failure(.timedOut))
        await vm.loadInitial()

        XCTAssertEqual(vm.ideas, ideas)
        XCTAssertNil(vm.savedCopyDate)
        XCTAssertNotNil(vm.loadErrorMessage)
    }

    // MARK: - Which page is kept

    /// Only the first page of "All" by "Most voted" is kept: a status tab or
    /// "Most recent" changes nothing. "All" is longer than one page here, so
    /// "Most recent" loads its own: since 0.3.5 an order on a board whose
    /// "All" fits one page sends nothing (``BoardReloadTests``).
    @MainActor
    func testOnlyAllByMostVotedIsKept() async {
        let copy = BoardCopyStore(defaults: nil)
        let vm = makeVM(copy: copy)
        state.enqueue(page([Row(id: "b", status: "planned")]))
        state.enqueue(noVotes)
        await vm.setStatusFilter(.planned)
        XCTAssertNil(copy.copy(for: makeClient().boardFingerprint), "a status tab")

        state.enqueue(page(rows, hasMore: true))
        state.enqueue(noVotes)
        await vm.setStatusFilter(nil)
        state.enqueue(page([Row(id: "c")], hasMore: true))
        await vm.setSort(.recent)
        XCTAssertEqual(vm.ideas.map(\.id), ["c"], "\"Most recent\" loaded its own page")
        XCTAssertEqual(copy.copy(for: makeClient().boardFingerprint)?.ideas.map(\.id), ["a", "b", "c"], "not the recent order")
    }

    // MARK: - Order and tabs here

    /// The copy is filtered and ordered here for the tab and order chosen,
    /// as the server orders them: votes then id, or date then id, each
    /// descending. The tabs' numbers are the copy's.
    @MainActor
    func testTheCopyIsFilteredAndOrderedHereForTheTabAndOrder() async {
        let copy = BoardCopyStore(defaults: nil)
        await loadOnce(into: copy)
        let vm = makeVM(copy: copy)
        state.enqueue(.failure(.timedOut))
        await vm.loadInitial()
        XCTAssertEqual(vm.ideas.map(\.id), ["a", "c", "b"], "most voted, then the greater id")

        state.enqueue(.failure(.timedOut))
        await vm.setSort(.recent)
        XCTAssertEqual(vm.ideas.map(\.id), ["b", "a", "c"], "most recent first")
        XCTAssertNotNil(vm.savedCopyDate)

        state.enqueue(.failure(.timedOut))
        await vm.setStatusFilter(.planned)
        XCTAssertEqual(vm.ideas.map(\.id), ["b"], "only the planned tab")
        XCTAssertEqual(vm.statusTabs.first { $0.status == .planned }?.count, 1, "the copy's numbers")
        XCTAssertEqual(vm.statusTabs.first { $0.status == nil }?.count, 3)

        state.enqueue(.failure(.timedOut))
        await vm.setStatusFilter(.shipped)
        XCTAssertTrue(vm.ideas.isEmpty, "a tab the copy has nothing in")
        XCTAssertNotNil(vm.savedCopyDate, "still the copy, with its notice")
    }

    /// Ties order by the greater id, as the server does.
    @MainActor
    func testLocalOrderBreaksTiesByTheGreaterID() {
        let date = Date(timeIntervalSince1970: 0)
        func idea(_ id: String, _ votes: Int, _ day: Double) -> Idea {
            Idea(id: id, title: id, status: .open, voteCount: votes, commentCount: 0, createdAt: date.addingTimeInterval(day * 86_400))
        }
        let ideas = [idea("a", 3, 1), idea("b", 3, 2), idea("c", 5, 1)]
        XCTAssertEqual(FeedbackListVM.locallyOrdered(ideas, status: nil, sort: .top).map(\.id), ["c", "b", "a"])
        XCTAssertEqual(FeedbackListVM.locallyOrdered(ideas, status: nil, sort: .recent).map(\.id), ["b", "c", "a"])
    }

    // MARK: - Limits

    /// At most 20 ideas, the first ones.
    @MainActor
    func testTheCopyKeepsTwentyIdeas() {
        let copy = BoardCopyStore(defaults: nil)
        let ideas = (0..<25).map {
            Idea(id: String(format: "%02d", $0), title: "T", status: .open, voteCount: 0, commentCount: 0, createdAt: Date())
        }
        copy.save(ideas, counts: nil, fingerprint: "f")
        XCTAssertEqual(copy.copy(for: "f")?.ideas.map(\.id), (0..<20).map { String(format: "%02d", $0) })
    }

    /// At most 128 KB encoded: ideas go from the end, never part of a text.
    @MainActor
    func testTheCopyStaysUnder128KBWithoutCuttingAText() throws {
        let suite = try isolatedSuite()
        let copy = BoardCopyStore(defaults: suite)
        let title = String(repeating: "T", count: 200)
        let description = String(repeating: "é", count: 5000)
        let ideas = (0..<20).map {
            Idea(id: "id-\($0)", title: title, description: description, status: .open, voteCount: 0, commentCount: 0, createdAt: Date())
        }
        copy.save(ideas, counts: nil, fingerprint: "f")

        let data = try XCTUnwrap(suite.data(forKey: BoardCopyStore.Key.boardCopy))
        XCTAssertLessThanOrEqual(data.count, BoardCopyStore.maxBytes)
        let kept = try XCTUnwrap(copy.copy(for: "f")).ideas
        XCTAssertLessThan(kept.count, 20)
        XCTAssertGreaterThan(kept.count, 0)
        XCTAssertEqual(kept.map(\.id), (0..<kept.count).map { "id-\($0)" }, "from the end")
        XCTAssertTrue(kept.allSatisfy { $0.description?.count == 5000 && $0.title.count == 200 }, "no text cut")
    }

    /// At most 30 days.
    @MainActor
    func testTheCopyLivesThirtyDays() {
        let clock = Clock()
        let copy = BoardCopyStore(defaults: nil, now: { clock.now })
        let savedAt = clock.now
        copy.save([], counts: nil, fingerprint: "f")

        clock.now = savedAt.addingTimeInterval(BoardCopyStore.lifetime - 1)
        XCTAssertNotNil(copy.copy(for: "f"), "29 days and some")
        clock.now = savedAt.addingTimeInterval(BoardCopyStore.lifetime)
        XCTAssertNil(copy.copy(for: "f"), "30 days")
        clock.now = savedAt
        XCTAssertNil(copy.copy(for: "f"), "forgotten, not hidden")
    }

    /// Another key or another server never shows the copy, and forgets it.
    @MainActor
    func testAnotherKeyOrURLNeverShowsTheCopy() async {
        for (key, url) in [("fz_pub_other", "https://feedzzie.test"), ("fz_pub_test", "https://other.test")] {
            let copy = BoardCopyStore(defaults: nil)
            await loadOnce(into: copy)
            XCTAssertNotNil(copy.copy(for: makeClient().boardFingerprint), "\(key) \(url): its own board has it")
            state.enqueue(.failure(.timedOut))
            let vm = makeVM(copy: copy, client: makeClient(apiKey: key, baseURL: url))
            await vm.loadInitial()

            XCTAssertTrue(vm.ideas.isEmpty, "\(key) \(url)")
            XCTAssertNil(vm.savedCopyDate, "\(key) \(url)")
            XCTAssertNil(copy.copy(for: makeClient().boardFingerprint), "\(key) \(url): forgotten")
        }
        XCTAssertNotEqual(
            BoardCopyStore.fingerprint(apiKey: "fz_pub_a", baseURL: URL(string: "https://x.test")!),
            BoardCopyStore.fingerprint(apiKey: "fz_pub_b", baseURL: URL(string: "https://x.test")!)
        )
        XCTAssertFalse(
            BoardCopyStore.fingerprint(apiKey: "fz_pub_a", baseURL: URL(string: "https://x.test")!).contains("fz_pub"),
            "the key is not written"
        )
    }

    /// What is written is public data only, under the SDK's own key, and a
    /// copy that does not read is forgotten.
    @MainActor
    func testOnlyPublicDataIsWritten() async throws {
        let suite = try isolatedSuite()
        let copy = BoardCopyStore(defaults: suite)
        await loadOnce(into: copy)

        let data = try XCTUnwrap(suite.data(forKey: "com.feedzzie.sdk.boardCopy"))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["savedAt", "fingerprint", "counts", "ideas"])
        let idea = try XCTUnwrap((object["ideas"] as? [[String: Any]])?.first)
        XCTAssertEqual(
            Set(idea.keys),
            ["id", "title", "description", "status", "voteCount", "commentCount", "createdAt", "topic", "authorRef"]
        )
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("anon-1"), "never the person's id")

        suite.set(Data("not json".utf8), forKey: "com.feedzzie.sdk.boardCopy")
        XCTAssertNil(copy.copy(for: makeClient().boardFingerprint))
        XCTAssertNil(suite.data(forKey: "com.feedzzie.sdk.boardCopy"))
    }

    // MARK: - The notice

    /// "Not available right now. Ideas from Nov 8.": the day as the person's
    /// language writes it, with no second period, and the year when it is
    /// not this one.
    func testTheNoticeSaysTheDayInThePersonsLanguage() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = ISO8601DateFormatter().date(from: "2026-11-08T10:00:00Z")!
        let now = ISO8601DateFormatter().date(from: "2026-11-10T10:00:00Z")!
        func day(_ locale: String, now: Date = now) -> String {
            FZSavedCopyNotice.day(date, now: now, calendar: calendar, locale: Locale(identifier: locale))
        }
        XCTAssertEqual(day("en_US"), "Nov 8")
        XCTAssertEqual(day("es_ES"), "8 nov")
        XCTAssertEqual(day("de_DE"), "8. Nov", "no period before the sentence's")
        XCTAssertEqual(day("fr_FR"), "8 nov")
        XCTAssertTrue(day("en_US", now: now.addingTimeInterval(60 * 86_400)).contains("2026"), "another year")
        XCTAssertEqual(
            FZSavedCopyNotice.text(savedAt: date, now: now, calendar: calendar, locale: Locale(identifier: "en_US")),
            FZStrings.format("feedzzie.list.savedCopy.notice", "Nov 8")
        )
    }

    // MARK: - Tests never read the real suite

    /// The board, "My ideas" and `/config` of the tests keep the copy and
    /// the writes waiting in memory: no test reads or writes the real suite.
    @MainActor
    func testTheTestSeamsReadNothingFromTheRealSuite() {
        let vm = FeedbackListVM(client: makeClient(), anonymousID: "anon-1")
        XCTAssertFalse(vm.storesPersist.boardCopy)
        XCTAssertFalse(vm.storesPersist.unsent)
        XCTAssertFalse(BoardCopyStore(defaults: nil).persists)
        XCTAssertFalse(UnsentWritesStore(defaults: nil).persists)
        let myIdeas = MyIdeasVM(client: makeClient(), store: SentIdeaStore(defaults: nil))
        XCTAssertFalse(myIdeas.unsentPersists, "its own store, in memory")
    }
}
