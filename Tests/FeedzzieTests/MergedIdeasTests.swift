import XCTest
@testable import Feedzzie

/// An idea sent from this device that the team merged into another (0.4.2):
/// `GET /api/widget/ideas/status` answers it `gone` with `merged_into`, the
/// main idea's id. "My ideas" keeps that id with the idea, reads the main
/// idea's title, shows "Merged into “X”" and opens the main idea from that row
/// alone. A gone idea without `merged_into` stays "Not published", as before.
final class MergedIdeasTests: XCTestCase {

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

    @MainActor
    private final class TestClock {
        private(set) var now = ContinuousClock().now

        func advance(_ duration: Duration) {
            now = now.advanced(by: duration)
        }
    }

    private func makeClient() -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            bundleId: nil,
            session: URLSession(configuration: state.makeConfiguration()),
            maxRetries: 0,
            pause: { _ in }
        )
    }

    private func idea(_ id: String, title: String? = nil, status: IdeaStatus = .open) -> Idea {
        Idea(id: id, title: title ?? "Idea \(id)", status: status, voteCount: 0, commentCount: 0,
             createdAt: Date(timeIntervalSince1970: 1_793_000_000))
    }

    /// `GET /ideas` as the server answers it, each row titled `title`.
    private func ideasPage(_ rows: [(id: String, title: String)]) -> MockResponse {
        let ideas = rows.map {
            #"""
            { "id": "\#($0.id)", "title": "\#($0.title)", "description": null, "status": "planned",
              "vote_count": 12, "comment_count": 3, "created_at": "2026-10-20T10:00:00.000Z",
              "author_ref": "author-x", "topic": null }
            """#
        }.joined(separator: ",")
        return .json(statusCode: 200, string: #"""
        { "ideas": [\#(ideas)], "total": \#(rows.count), "hasMore": false,
          "pagination": { "page": 1, "per_page": 20, "total": \#(rows.count), "total_pages": 1, "has_more": false } }
        """#)
    }

    /// `GET /ideas/status` with each entry as written.
    private func statuses(_ entries: [String]) -> MockResponse {
        .json(statusCode: 200, string: #"{ "ideas": [\#(entries.joined(separator: ","))] }"#)
    }

    private func askedIDs(_ request: URLRequest) -> [String] {
        request.url
            .flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems?.first { $0.name == "ids" }?
            .value?.split(separator: ",").map(String.init) ?? []
    }

    private var sent: [String] {
        state.capturedRequests.map { "\($0.httpMethod ?? "GET") \(($0.url?.path ?? "").replacingOccurrences(of: "/api/widget", with: "")) \(askedIDs($0).joined(separator: ","))" }
    }

    // MARK: - Decoding

    /// `merged_into` reads when it is a non-empty string on a gone idea; left
    /// out, `null`, empty, of another type or on another status, it is `nil`,
    /// and the entry reads as before. An unknown status still reads pending.
    func testTheStatusReadKeepsMergedIntoOnlyWhenTheServerSendsIt() async throws {
        state.enqueue(statuses([
            #"{ "id": "present", "status": "gone", "merged_into": "main-1" }"#,
            #"{ "id": "missing", "status": "gone" }"#,
            #"{ "id": "null", "status": "gone", "merged_into": null }"#,
            #"{ "id": "empty", "status": "gone", "merged_into": "" }"#,
            #"{ "id": "number", "status": "gone", "merged_into": 7 }"#,
            #"{ "id": "approved", "status": "approved", "merged_into": "main-2" }"#,
            #"{ "id": "unknown", "status": "needs_changes" }"#,
        ]))
        let reviews = try await makeClient().reviews(
            ideaIds: ["present", "missing", "null", "empty", "number", "approved", "unknown"]
        )
        XCTAssertEqual(reviews, [
            "present": FZIdeaReview(status: .gone, mergedInto: "main-1"),
            "missing": FZIdeaReview(status: .gone),
            "null": FZIdeaReview(status: .gone),
            "empty": FZIdeaReview(status: .gone),
            "number": FZIdeaReview(status: .gone),
            "approved": FZIdeaReview(status: .approved),
            "unknown": FZIdeaReview(status: .pending),
        ])
        XCTAssertNil(reviews["missing"]?.mergedInto)
        XCTAssertNil(reviews["null"]?.mergedInto)

        state.enqueue(statuses([
            #"{ "id": "present", "status": "gone", "merged_into": "main-1" }"#,
            #"{ "id": "missing", "status": "gone" }"#,
        ]))
        let statusesOnly = try await makeClient().reviewStatus(ideaIds: ["present", "missing"])
        XCTAssertEqual(statusesOnly, ["present": .gone, "missing": .gone], "the read the board uses is unchanged")
    }

    // MARK: - The record

    /// The record keeps the main idea's id and title with the idea in the
    /// suite, so a new store on it (the app's next launch) has them; and an
    /// app that empties the suite wipes them with the rest.
    @MainActor
    func testTheRecordKeepsTheMainIdeaAndAnEraseWipesIt() throws {
        let name = temporarySuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let store = SentIdeaStore(defaults: defaults)
        store.record(idea("merged-1", title: "Night theme"), pending: true)
        store.update(reviews: ["merged-1": FZIdeaReview(status: .gone, mergedInto: "main-1")])
        store.update(mainIdeas: [idea("main-1", title: "Dark mode")], asked: ["main-1"])

        let relaunched = SentIdeaStore(defaults: defaults)
        let kept = try XCTUnwrap(relaunched.ideas.first)
        XCTAssertEqual(kept.review, .notPublished)
        XCTAssertEqual(kept.mergedInto, "main-1")
        XCTAssertEqual(kept.mergedIntoTitle, "Dark mode")
        XCTAssertEqual(kept.mainIdeaID, "main-1")
        XCTAssertEqual(relaunched.idsToAsk, ["merged-1"], "a merged idea is asked about again")
        XCTAssertEqual(relaunched.mainIdeaIDs, ["main-1"])

        // An "Erase all data" while the app runs, key by key.
        let app = try XCTUnwrap(UserDefaults(suiteName: name))
        let keys = (app.persistentDomain(forName: name) ?? [:]).keys
        XCTAssertFalse(keys.isEmpty)
        for key in keys { app.removeObject(forKey: key) }

        XCTAssertEqual(store.ideas, [])
        XCTAssertEqual(store.mainIdeaIDs, [])
        XCTAssertEqual(store.shown, [], "no merged row is left to open")
        store.update(mainIdeas: [idea("main-1", title: "Dark mode")], asked: ["main-1"])
        store.update(reviews: ["merged-1": FZIdeaReview(status: .gone, mergedInto: "main-1")])
        XCTAssertNil(defaults.object(forKey: SentIdeaStore.Key.sentIdeas), "nothing was written back")
        XCTAssertEqual(SentIdeaStore(defaults: defaults).ideas, [])
    }

    /// A merged idea the server later says is gone without `merged_into` (its
    /// main idea is no longer on the board) is not published, as before, and
    /// forgets the main idea; one merged into another main forgets the old
    /// title.
    @MainActor
    func testAMergedIdeaGoneWithoutMergedIntoIsNotPublished() {
        let store = SentIdeaStore(defaults: nil)
        store.record(idea("a", title: "Night theme"), pending: true)
        store.update(reviews: ["a": FZIdeaReview(status: .gone, mergedInto: "main-1")])
        store.update(mainIdeas: [idea("main-1", title: "Dark mode")], asked: ["main-1"])
        XCTAssertEqual(store.ideas.first?.mergedIntoTitle, "Dark mode")

        store.update(reviews: ["a": FZIdeaReview(status: .gone, mergedInto: "main-2")])
        XCTAssertEqual(store.ideas.first?.mergedInto, "main-2")
        XCTAssertNil(store.ideas.first?.mergedIntoTitle, "the old main's title is not the new one's")

        store.update(reviews: ["a": .gone])
        let gone = store.ideas.first
        XCTAssertEqual(gone?.review, .notPublished)
        XCTAssertNil(gone?.mergedInto)
        XCTAssertNil(gone?.mainIdeaID)
        XCTAssertEqual(store.idsToAsk, [], "not published again: a final state")
        XCTAssertEqual(FZMyIdeaLabel.label(for: gone!).badge, .notPublished)
    }

    // MARK: - The row

    /// "Merged into “X”" with the main idea's title, "Merged into another
    /// idea" without one (never an empty quote), and "Merged" — never "Not
    /// published". A gone idea without `merged_into` stays "Not published".
    @MainActor
    func testTheMergedRowSaysWhatItWasMergedInto() {
        let withTitle = SentIdea(id: "a", title: "Night theme", sentAt: nil, review: .notPublished,
                                 mergedInto: "main-1", mergedIntoTitle: "Dark mode")
        XCTAssertEqual(FZMyIdeaLabel.label(for: withTitle), FZMyIdeaLabel(
            detail: FZStrings.format("feedzzie.myIdeas.merged.detail", "Dark mode"),
            badge: .merged
        ))
        XCTAssertTrue(FZMyIdeaLabel.label(for: withTitle).detail?.contains("Dark mode") == true)

        for title in [nil, "", "   "] as [String?] {
            var untitled = withTitle
            untitled.mergedIntoTitle = title
            XCTAssertEqual(FZMyIdeaLabel.label(for: untitled), FZMyIdeaLabel(
                detail: FZStrings.string("feedzzie.myIdeas.merged.detail.untitled"),
                badge: .merged
            ), "\(String(describing: title))")
        }

        let rejected = SentIdea(id: "b", title: "B", sentAt: nil, review: .notPublished)
        XCTAssertEqual(FZMyIdeaLabel.label(for: rejected), FZMyIdeaLabel(
            detail: FZStrings.string("feedzzie.myIdeas.notPublished.detail"),
            badge: .notPublished
        ))
        var takenDown = rejected
        takenDown.wasPublished = true
        XCTAssertEqual(FZMyIdeaLabel.label(for: takenDown).badge, .notPublished)
    }

    /// Every language says the three new texts, the detail keeps its one
    /// `%@`, and English and Spanish say what the ask says.
    func testTheNewTextsAreInEveryLanguage() throws {
        let languages = ["cs", "de", "en", "es", "fr", "it", "nb", "nl", "pl", "pt", "sv", "uk"]
        func value(_ key: String, _ language: String) throws -> String {
            let path = try XCTUnwrap(Bundle.module.path(forResource: language, ofType: "lproj"), language)
            return try XCTUnwrap(Bundle(path: path)).localizedString(forKey: key, value: nil, table: nil)
        }
        for language in languages {
            for key in ["feedzzie.myIdeas.merged", "feedzzie.myIdeas.merged.detail", "feedzzie.myIdeas.merged.detail.untitled"] {
                let text = try value(key, language)
                XCTAssertNotEqual(text, key, "\(language) \(key)")
                XCTAssertFalse(text.isEmpty, "\(language) \(key)")
            }
            let detail = try value("feedzzie.myIdeas.merged.detail", language)
            XCTAssertEqual(detail.components(separatedBy: "%@").count, 2, "\(language): \(detail)")
        }
        XCTAssertEqual(try value("feedzzie.myIdeas.merged.detail", "es"), "Fusionada con «%@»")
        XCTAssertEqual(try value("feedzzie.myIdeas.merged.detail", "en"), "Merged into “%@”")
        XCTAssertEqual(try value("feedzzie.myIdeas.merged", "es"), "Fusionada")
        XCTAssertEqual(try value("feedzzie.myIdeas.merged", "en"), "Merged")
    }

    /// "Merged" reads on its fill, and on the card, in light and dark.
    func testTheMergedLabelReadsInLightAndDark() {
        let colors = FZPalette.merged
        XCTAssertGreaterThanOrEqual(colors.lightInk.contrastRatio(with: colors.lightFill), 4.5)
        XCTAssertGreaterThanOrEqual(colors.darkInk.contrastRatio(with: colors.darkFill), 4.5)
        XCTAssertNotEqual(colors, FZPalette.notPublished, "it never looks like \"Not published\"")
    }

    // MARK: - Loading and opening

    /// A load asks how each idea stands, takes in `merged_into`, reads the
    /// main idea's title with one more `GET /ideas?ids=` and shows "Merged
    /// into “Dark mode”". Only the merged row opens, on the main idea; the
    /// published and not-published rows open nothing.
    @MainActor
    func testALoadReadsTheMainTitleAndOnlyTheMergedRowOpensTheMainIdea() async throws {
        let store = SentIdeaStore(defaults: nil)
        store.record(idea("rejected-1", title: "Rejected"), pending: true)
        store.record(idea("public-1", title: "Public"), pending: true)
        store.record(idea("merged-1", title: "Night theme"), pending: true)
        state.enqueue(ideasPage([("public-1", "Public")]))
        state.enqueue(statuses([
            #"{ "id": "merged-1", "status": "gone", "merged_into": "main-1" }"#,
            #"{ "id": "rejected-1", "status": "gone" }"#,
        ]))
        state.enqueue(ideasPage([("main-1", "Dark mode")]))
        let screen = MyIdeasVM(client: makeClient(), store: store)

        await screen.load()

        XCTAssertFalse(screen.loadFailed)
        XCTAssertEqual(sent, [
            "GET /ideas merged-1,public-1,rejected-1",
            "GET /ideas/status merged-1,rejected-1",
            "GET /ideas main-1",
        ])
        let merged = try XCTUnwrap(screen.ideas.first { $0.id == "merged-1" })
        XCTAssertEqual(FZMyIdeaLabel.label(for: merged), FZMyIdeaLabel(
            detail: FZStrings.format("feedzzie.myIdeas.merged.detail", "Dark mode"), badge: .merged
        ))
        let rejected = try XCTUnwrap(screen.ideas.first { $0.id == "rejected-1" })
        XCTAssertEqual(FZMyIdeaLabel.label(for: rejected).badge, .notPublished)
        let published = try XCTUnwrap(screen.ideas.first { $0.id == "public-1" })

        XCTAssertNil(screen.ideaOpened(by: published))
        XCTAssertNil(screen.ideaOpened(by: rejected))
        screen.open(published)
        screen.open(rejected)
        XCTAssertNil(screen.openedIdea, "the other rows open nothing")

        XCTAssertEqual(screen.ideaOpened(by: merged)?.id, "main-1")
        screen.open(merged)
        XCTAssertEqual(screen.openedIdea?.id, "main-1")
        XCTAssertEqual(screen.openedIdea?.title, "Dark mode")

        // The screen opened again within the wait sends nothing and still
        // opens the main idea.
        let before = state.requestCount
        let reopened = MyIdeasVM(client: makeClient(), store: store)
        await reopened.load()
        XCTAssertEqual(state.requestCount, before)
        XCTAssertEqual(reopened.ideaOpened(by: merged)?.id, "main-1")
    }

    /// A main idea that is itself an idea this device sent, listed by the
    /// load, is not asked about again.
    @MainActor
    func testAMainIdeaTheLoadListedIsNotReadAgain() async throws {
        let store = SentIdeaStore(defaults: nil)
        store.record(idea("main-1", title: "Dark mode"), pending: true)
        store.record(idea("merged-1", title: "Night theme"), pending: true)
        state.enqueue(ideasPage([("main-1", "Dark mode, everywhere")]))
        state.enqueue(statuses([#"{ "id": "merged-1", "status": "gone", "merged_into": "main-1" }"#]))
        let screen = MyIdeasVM(client: makeClient(), store: store)

        await screen.load()

        XCTAssertEqual(sent, ["GET /ideas merged-1,main-1", "GET /ideas/status merged-1"])
        let merged = try XCTUnwrap(screen.ideas.first { $0.id == "merged-1" })
        XCTAssertEqual(merged.mergedIntoTitle, "Dark mode, everywhere")
        XCTAssertEqual(screen.ideaOpened(by: merged)?.id, "main-1")
    }

    /// When the main idea's title cannot be read, the row says "Merged into
    /// another idea" and never "Not published"; the load says it failed and
    /// the next one reads the title.
    @MainActor
    func testWithoutTheMainTitleTheRowStillSaysMerged() async throws {
        let clock = TestClock()
        let store = SentIdeaStore(defaults: nil, clock: { clock.now })
        store.record(idea("merged-1", title: "Night theme"), pending: true)
        state.enqueue(ideasPage([]))
        state.enqueue(statuses([#"{ "id": "merged-1", "status": "gone", "merged_into": "main-1" }"#]))
        state.enqueue(.failure(.notConnectedToInternet))
        let screen = MyIdeasVM(client: makeClient(), store: store)

        await screen.load()

        XCTAssertTrue(screen.loadFailed)
        let merged = try XCTUnwrap(screen.ideas.first)
        XCTAssertEqual(FZMyIdeaLabel.label(for: merged), FZMyIdeaLabel(
            detail: FZStrings.string("feedzzie.myIdeas.merged.detail.untitled"), badge: .merged
        ))
        XCTAssertNil(screen.ideaOpened(by: merged), "nothing read to open yet")

        state.enqueue(ideasPage([]))
        state.enqueue(statuses([#"{ "id": "merged-1", "status": "gone", "merged_into": "main-1" }"#]))
        state.enqueue(ideasPage([("main-1", "Dark mode")]))
        await screen.load()

        XCTAssertFalse(screen.loadFailed)
        XCTAssertEqual(screen.ideas.first?.mergedIntoTitle, "Dark mode")
        XCTAssertEqual(screen.ideaOpened(by: try XCTUnwrap(screen.ideas.first))?.id, "main-1")
    }
}
