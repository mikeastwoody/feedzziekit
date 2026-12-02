import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.1.5: on a board that reviews each idea before it is public,
/// a new idea is not in the approved list, so it used to vanish from the board
/// of whoever sent it on the next load. Now the board says it arrived and will
/// be published once reviewed, and keeps it on the sender's device with an
/// "In review" label until the server lists it or, asked when the board
/// opens, says it is approved or gone; 90 days at most.
///
/// The server says so with `pending` on the created idea, as it does for
/// comments. An older server sends no `pending`: then the idea goes on top of
/// the board, as in 0.1.4.
@available(iOS 17, macOS 14, *)
final class PendingIdeaTests: XCTestCase {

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

    // MARK: - Helpers

    @MainActor
    private func makeVM(pendingIdeas: PendingIdeaStore, perPage: Int = 20, maxRetries: Int = 0) -> FeedbackListVM {
        let client = FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: maxRetries
        )
        return FeedbackListVM(client: client, anonymousID: "anon-1", pendingIdeas: pendingIdeas, perPage: perPage)
    }

    /// `POST /ideas` response for "new-1", with `pending` when given.
    private func createdJSON(pending: Bool?) -> String {
        let flag = pending.map { #", "pending": \#($0)"# } ?? ""
        return #"""
        { "idea": { "id": "new-1", "title": "Widgets", "description": "On the lock screen", "status": "open",
          "vote_count": 0, "comment_count": 0, "created_at": "2026-10-27T10:00:00.000Z", "topic": null }\#(flag) }
        """#
    }

    /// One page of `GET /ideas` with these ids.
    private func pageJSON(_ ids: [String], hasMore: Bool = false) -> String {
        let ideas = ids.map {
            #"""
            { "id": "\#($0)", "title": "Idea \#($0)", "description": null, "status": "open",
              "vote_count": 1, "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z", "topic": null }
            """#
        }.joined(separator: ",")
        return #"""
        { "ideas": [\#(ideas)], "total": \#(ids.count), "hasMore": \#(hasMore),
          "pagination": { "page": 1, "per_page": 20, "total": \#(ids.count), "total_pages": 1, "has_more": \#(hasMore) } }
        """#
    }

    /// `POST /votes/batch` response: none voted.
    private let noVotesJSON = #"{ "votes": {} }"#

    /// `GET /ideas/status` response with these statuses.
    private func statusJSON(_ statuses: [(id: String, status: String)]) -> String {
        let entries = statuses.map { #"{ "id": "\#($0.id)", "status": "\#($0.status)" }"# }
        return #"{ "ideas": [\#(entries.joined(separator: ","))] }"#
    }

    /// The `GET /ideas/status` requests sent so far.
    private var statusRequests: [URLRequest] {
        state.capturedRequests.filter { $0.url?.path == "/api/widget/ideas/status" }
    }

    /// The ids a `GET /ideas/status` request asks about.
    private func askedIDs(_ request: URLRequest?) -> [String] {
        request?.url
            .flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems?.first { $0.name == "ids" }?
            .value?.split(separator: ",").map(String.init) ?? []
    }

    private func idea(_ id: String) -> Idea {
        Idea(id: id, title: "Idea \(id)", status: .open, voteCount: 0, commentCount: 0, createdAt: .now)
    }

    @MainActor
    private func submit(_ vm: FeedbackListVM) async -> Idea? {
        await vm.submitIdea(title: "Widgets", description: "On the lock screen", email: nil)
    }

    private let notice = "feedzzie.ideas.pending"

    // MARK: - The data

    func testPostIdeaDecodesThePendingFlag() async throws {
        let client = FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: 0
        )
        state.enqueue(.json(statusCode: 201, string: createdJSON(pending: true)))
        state.enqueue(.json(statusCode: 201, string: createdJSON(pending: false)))
        state.enqueue(.json(statusCode: 201, string: createdJSON(pending: nil)))

        let pending = try await client.postIdea(title: "Widgets", anonymousId: "anon-1")
        let approved = try await client.postIdea(title: "Widgets", anonymousId: "anon-1")
        let olderServer = try await client.postIdea(title: "Widgets", anonymousId: "anon-1")

        XCTAssertEqual(pending.pending, true)
        XCTAssertEqual(approved.pending, false)
        XCTAssertNil(olderServer.pending, "an older server sends no flag")
        XCTAssertEqual(olderServer.idea.id, "new-1")
    }

    // MARK: - Pending

    @MainActor
    func testAnIdeaAwaitingReviewShowsInReviewWithTheNotice() async {
        let defaults = UserDefaults(suiteName: temporarySuiteName())!
        let vm = makeVM(pendingIdeas: PendingIdeaStore(defaults: defaults))
        state.enqueue(.json(statusCode: 201, string: createdJSON(pending: true)))

        let created = await submit(vm)

        XCTAssertEqual(created?.id, "new-1", "the form closes: the idea was sent")
        XCTAssertEqual(vm.pendingNotice, FZStrings.string(notice))
        XCTAssertEqual(vm.pendingIdeas.map(\.id), ["new-1"])
        XCTAssertEqual(vm.pendingIdeas.first?.title, "Widgets")
        XCTAssertEqual(vm.pendingIdeas.first?.description, "On the lock screen")
        XCTAssertFalse(vm.ideas.contains { $0.id == "new-1" }, "not among the board's ideas: no votes, no actions")
        XCTAssertEqual(state.requestCount, 1, "the flag is enough: no list is asked for")

        // The next load, which carries only approved ideas, keeps it in review
        // while the server says it is pending, and so does a relaunch.
        state.enqueue(.json(statusCode: 200, string: pageJSON(["a", "b"])))
        state.enqueue(.json(statusCode: 200, string: noVotesJSON))
        state.enqueue(.json(statusCode: 200, string: statusJSON([("new-1", "pending")])))
        await vm.loadInitial()
        XCTAssertEqual(askedIDs(statusRequests.last), ["new-1"])
        XCTAssertEqual(vm.pendingIdeas.map(\.id), ["new-1"])
        XCTAssertEqual(PendingIdeaStore(defaults: defaults).active().map(\.id), ["new-1"])
    }

    @MainActor
    func testAnIdeaApprovedAtOnceGoesOnTheBoardWithoutTheNotice() async {
        let store = PendingIdeaStore(defaults: nil)
        let vm = makeVM(pendingIdeas: store)
        state.enqueue(.json(statusCode: 201, string: createdJSON(pending: false)))

        _ = await submit(vm)

        XCTAssertEqual(vm.ideas.first?.id, "new-1", "on top of the board, as before")
        XCTAssertNil(vm.pendingNotice)
        XCTAssertTrue(vm.pendingIdeas.isEmpty)
        XCTAssertTrue(store.active().isEmpty)
    }

    @MainActor
    func testAnIdeaLeavesInReviewOnceTheServerListsIt() async {
        let store = PendingIdeaStore(defaults: nil)
        let vm = makeVM(pendingIdeas: store)
        state.enqueue(.json(statusCode: 201, string: createdJSON(pending: true)))
        _ = await submit(vm)
        XCTAssertEqual(vm.pendingIdeas.map(\.id), ["new-1"])

        // Approved: the server lists it, on a later page here.
        state.enqueue(.json(statusCode: 200, string: pageJSON(["a"], hasMore: true)))
        state.enqueue(.json(statusCode: 200, string: noVotesJSON))
        state.enqueue(.json(statusCode: 200, string: statusJSON([("new-1", "pending")])))
        await vm.loadInitial()
        XCTAssertEqual(vm.pendingIdeas.map(\.id), ["new-1"], "not listed yet")
        state.enqueue(.json(statusCode: 200, string: pageJSON(["new-1"])))
        await vm.loadMore()

        XCTAssertTrue(vm.pendingIdeas.isEmpty, "listed: it shows once, as an idea of the board")
        XCTAssertTrue(vm.ideas.contains { $0.id == "new-1" })
        XCTAssertTrue(store.active().isEmpty, "and is forgotten")
    }

    /// While the rest of the reload is still on its way (the vote batch
    /// retries here), an idea the first page lists no longer shows in review:
    /// it never shows twice.
    @MainActor
    func testAnIdeaListedOnReloadLeavesInReviewAtOnce() async throws {
        let vm = makeVM(pendingIdeas: PendingIdeaStore(defaults: nil), maxRetries: 1)
        state.enqueue(.json(statusCode: 201, string: createdJSON(pending: true)))
        _ = await submit(vm)
        XCTAssertEqual(vm.pendingIdeas.map(\.id), ["new-1"])

        state.enqueue(.json(statusCode: 200, string: pageJSON(["new-1"])))
        state.enqueue(MockResponse(statusCode: 429, headers: ["Retry-After": "0.3"]))
        state.enqueue(.json(statusCode: 200, string: noVotesJSON))
        let reload = Task { await vm.loadInitial() }
        for _ in 0..<2_000 where state.requestCount < 3 {
            try await Task.sleep(nanoseconds: 1_000_000)
        }

        XCTAssertEqual(state.requestCount, 3, "the vote batch waits to retry")
        XCTAssertEqual(vm.ideas.map(\.id), ["new-1"])
        XCTAssertTrue(vm.pendingIdeas.isEmpty, "listed: no longer in review")
        await reload.value
        XCTAssertTrue(vm.pendingIdeas.isEmpty)
    }

    @MainActor
    func testAnIdeaInReviewExpiresAfterNinetyDays() {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let defaults = UserDefaults(suiteName: temporarySuiteName())!
        let store = PendingIdeaStore(defaults: defaults, now: { now })
        store.add(Idea(id: "new-1", title: "Widgets", status: .open, voteCount: 0, commentCount: 0, createdAt: now))

        now += 89 * 24 * 60 * 60
        XCTAssertEqual(store.active().map(\.id), ["new-1"])

        now += 2 * 24 * 60 * 60
        XCTAssertTrue(store.active().isEmpty, "a safety net, whatever the server says")
        XCTAssertTrue(PendingIdeaStore(defaults: defaults, now: { now }).active().isEmpty, "forgotten on disk too")
        XCTAssertEqual(PendingIdeaStore.lifetime, 90 * 24 * 60 * 60)
    }

    @MainActor
    func testAStatusFilterHidesTheIdeasInReview() async throws {
        let store = PendingIdeaStore(defaults: nil)
        store.add(idea("new-1"))
        let vm = makeVM(pendingIdeas: store, maxRetries: 1)

        // A board longer than one page, so the filter loads its own page:
        // since 0.3.5 a board whose "All" fits one page sends nothing for it.
        state.enqueue(.json(statusCode: 200, string: pageJSON(["a"], hasMore: true)))
        state.enqueue(.json(statusCode: 200, string: noVotesJSON))
        state.enqueue(.json(statusCode: 200, string: statusJSON([("new-1", "pending")])))
        await vm.loadInitial()
        XCTAssertEqual(vm.pendingIdeas.map(\.id), ["new-1"])

        // Hidden as soon as the filter is on, while its first page is still
        // on its way (it waits to retry here).
        state.enqueue(MockResponse(statusCode: 429, headers: ["Retry-After": "0.3"]))
        state.enqueue(.json(statusCode: 200, string: pageJSON([])))
        let filtering = Task { await vm.setStatusFilter(.shipped) }
        for _ in 0..<2_000 where state.requestCount < 4 {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertEqual(state.requestCount, 4, "the filtered page waits to retry")
        XCTAssertTrue(vm.pendingIdeas.isEmpty)
        await filtering.value
        XCTAssertTrue(vm.pendingIdeas.isEmpty)
        XCTAssertEqual(statusRequests.count, 1, "not asked while they do not show")
        XCTAssertEqual(store.active().map(\.id), ["new-1"], "still kept for the unfiltered board")
    }

    // MARK: - How the review stands

    @MainActor
    func testOpeningTheBoardForgetsApprovedAndGoneIdeasAndKeepsPendingOnes() async {
        let store = PendingIdeaStore(defaults: nil)
        ["gone-1", "approved-1", "pending-1"].forEach { store.add(idea($0)) }
        let vm = makeVM(pendingIdeas: store)
        state.enqueue(.json(statusCode: 200, string: pageJSON([])))
        state.enqueue(.json(statusCode: 200, string: statusJSON([
            ("pending-1", "pending"), ("approved-1", "approved"), ("gone-1", "gone"),
        ])))

        await vm.loadInitial()

        let check = statusRequests.last
        XCTAssertEqual(check?.httpMethod, "GET")
        XCTAssertEqual(check?.value(forHTTPHeaderField: "X-Feedzzie-Key"), "fz_pub_test")
        XCTAssertEqual(askedIDs(check), ["pending-1", "approved-1", "gone-1"])
        XCTAssertEqual(vm.pendingIdeas.map(\.id), ["pending-1"], "approved shows on the board, gone is rejected or deleted")
        XCTAssertEqual(store.active().map(\.id), ["pending-1"])
        XCTAssertNil(vm.errorMessage)
    }

    /// A status this SDK does not know keeps the idea "In review": it never
    /// reads as gone, and it does not cost the answers around it.
    @MainActor
    func testAnUnknownStatusKeepsTheIdeaInReview() async {
        let store = PendingIdeaStore(defaults: nil)
        ["approved-1", "unknown-1"].forEach { store.add(idea($0)) }
        let vm = makeVM(pendingIdeas: store)
        state.enqueue(.json(statusCode: 200, string: pageJSON([])))
        state.enqueue(.json(statusCode: 200, string: statusJSON([
            ("unknown-1", "needs_changes"), ("approved-1", "approved"),
        ])))

        await vm.loadInitial()

        XCTAssertEqual(vm.pendingIdeas.map(\.id), ["unknown-1"])
        XCTAssertEqual(store.active().map(\.id), ["unknown-1"])
        XCTAssertNil(vm.errorMessage)
    }

    @MainActor
    func testAFailedStatusRequestChangesNothingAndShowsNoError() async {
        let store = PendingIdeaStore(defaults: nil)
        store.add(idea("new-1"))
        let vm = makeVM(pendingIdeas: store)
        state.enqueue(.json(statusCode: 200, string: pageJSON([])))
        state.enqueue(.json(statusCode: 500, string: #"{ "error": "Down" }"#))

        await vm.loadInitial()

        XCTAssertEqual(statusRequests.count, 1)
        XCTAssertEqual(vm.pendingIdeas.map(\.id), ["new-1"])
        XCTAssertEqual(store.active().map(\.id), ["new-1"])
        XCTAssertNil(vm.errorMessage)
    }

    @MainActor
    func testWithoutIdeasInReviewNoStatusRequestIsSent() async {
        let vm = makeVM(pendingIdeas: PendingIdeaStore(defaults: nil))
        state.enqueue(.json(statusCode: 200, string: pageJSON([])))

        await vm.loadInitial()

        XCTAssertEqual(state.requestCount, 1, "only the board's page")
        XCTAssertTrue(statusRequests.isEmpty)
    }

    @MainActor
    func testOnlyTheTwentyMostRecentIdeasInReviewAreAskedAbout() async {
        let store = PendingIdeaStore(defaults: nil)
        let sent = (0..<25).map { "idea-\($0)" }
        sent.forEach { store.add(idea($0)) }
        let vm = makeVM(pendingIdeas: store)
        state.enqueue(.json(statusCode: 200, string: pageJSON([])))
        state.enqueue(.json(statusCode: 200, string: statusJSON(sent.map { (id: $0, status: "pending") })))

        await vm.loadInitial()

        XCTAssertEqual(askedIDs(statusRequests.last), Array(sent.suffix(20).reversed()), "the server takes 20 at most")
        XCTAssertEqual(vm.pendingIdeas.count, 25, "the older ones still show")
    }

    // MARK: - An older server (no `pending`)

    @MainActor
    func testWithoutThePendingFlagASentIdeaGoesOnTopAsIn014() async {
        let store = PendingIdeaStore(defaults: nil)
        let vm = makeVM(pendingIdeas: store)
        state.enqueue(.json(statusCode: 201, string: createdJSON(pending: nil)))

        let created = await submit(vm)

        XCTAssertEqual(created?.id, "new-1")
        XCTAssertEqual(vm.ideas.map(\.id), ["new-1"], "on top of the board")
        XCTAssertNil(vm.pendingNotice)
        XCTAssertTrue(vm.pendingIdeas.isEmpty)
        XCTAssertTrue(store.active().isEmpty)
        XCTAssertEqual(state.requestCount, 1, "nothing else is asked for")
    }

    // MARK: - The text

    func testTheNoticeAndTheLabelComeInEveryLanguage() throws {
        let languages = ["en", "es", "pt", "uk", "de", "cs", "fr", "nb", "pl", "sv", "it", "nl"]
        let missing = "\u{1}MISSING\u{1}"
        var notices: Set<String> = []
        for language in languages {
            let path = try XCTUnwrap(Bundle.module.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            let text = bundle.localizedString(forKey: notice, value: missing, table: nil)
            let label = bundle.localizedString(forKey: "feedzzie.ideas.inReview", value: missing, table: nil)
            XCTAssertNotEqual(text, missing, language)
            XCTAssertNotEqual(label, missing, language)
            notices.insert(text)
            if language == "es" {
                XCTAssertEqual(text, "Tu idea llegó; la publicaremos cuando la revisemos.")
                XCTAssertEqual(label, "En revisión")
            }
        }
        XCTAssertEqual(notices.count, languages.count, "each language has its own text")
    }
}
