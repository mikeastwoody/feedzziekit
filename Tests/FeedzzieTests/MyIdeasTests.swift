import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.3.0: "My ideas", every idea this device sent, in review,
/// public with its votes and status, or not published.
///
/// The record keeps an idea through its review, approved or rejected, where
/// ``PendingIdeaStore`` forgets it; a device upgraded from 0.2.4 or 0.3.0
/// starts from what those versions kept. The screen asks the server about the
/// ideas still in review or public, 20 ids at a time, `GET /ideas?ids=` first
/// and `GET /ideas/status` only for the ids it left out, and keeps only the
/// ideas it asked about, as an older server ignores `ids` and answers its
/// first page. After a load it waits ten seconds for every 20 ideas it asked
/// about before it asks again, opened again or pulled. Every response here is
/// shaped as the server's `GET /api/widget/ideas?ids=` and
/// `GET /api/widget/ideas/status` answer it.
@available(iOS 16, macOS 13, *)
final class MyIdeasTests: XCTestCase {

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
    private final class TestClock {
        private(set) var now = ContinuousClock().now

        func advance(_ duration: Duration) {
            now = now.advanced(by: duration)
        }
    }

    private func makeClient(maxRetries: Int = 0) -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            bundleId: nil,
            session: URLSession(configuration: state.makeConfiguration()),
            maxRetries: maxRetries,
            pause: { _ in }
        )
    }

    @MainActor
    private func makeScreen(_ store: SentIdeaStore) -> MyIdeasVM {
        MyIdeasVM(client: makeClient(), store: store)
    }

    private func isolatedDefaults() -> UserDefaults {
        UserDefaults(suiteName: temporarySuiteName())!
    }

    private func idea(_ id: String, title: String? = nil, status: IdeaStatus = .open, votes: Int = 0) -> Idea {
        Idea(id: id, title: title ?? "Idea \(id)", status: status, voteCount: votes, commentCount: 0,
             createdAt: Date(timeIntervalSince1970: 1_793_000_000))
    }

    /// `GET /ideas` as the server answers it: the list's own row and envelope,
    /// `counts` of the whole project.
    private func ideasPage(_ rows: [(id: String, status: String, votes: Int)]) -> MockResponse {
        let ideas = rows.map {
            #"""
            { "id": "\#($0.id)", "title": "Board \#($0.id)", "description": null, "status": "\#($0.status)",
              "vote_count": \#($0.votes), "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z",
              "author_ref": "author-x", "topic": null }
            """#
        }.joined(separator: ",")
        return .json(statusCode: 200, string: #"""
        { "ideas": [\#(ideas)], "total": \#(rows.count), "hasMore": false,
          "pagination": { "page": 1, "per_page": 20, "total": \#(rows.count), "total_pages": 1, "has_more": false },
          "counts": { "all": 40, "open": 30, "planned": 5, "in_progress": 3, "shipped": 2 } }
        """#)
    }

    /// `GET /ideas/status`: one entry per id asked, in that order.
    private func statuses(_ entries: [(id: String, status: String)]) -> MockResponse {
        let list = entries.map { #"{ "id": "\#($0.id)", "status": "\#($0.status)" }"# }.joined(separator: ",")
        return .json(statusCode: 200, string: #"{ "ideas": [\#(list)] }"#)
    }

    /// The ids a request asks about.
    private func askedIDs(_ request: URLRequest) -> [String] {
        request.url
            .flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems?.first { $0.name == "ids" }?
            .value?.split(separator: ",").map(String.init) ?? []
    }

    /// The requests sent, as "GET /ideas", "GET /ideas/status".
    private var sent: [String] {
        state.capturedRequests.map { "\($0.httpMethod ?? "GET") \(($0.url?.path ?? "").replacingOccurrences(of: "/api/widget", with: ""))" }
    }

    private func requests(to path: String) -> [URLRequest] {
        state.capturedRequests.filter { $0.url?.path == "/api/widget\(path)" }
    }

    // MARK: - The record keeps an idea through its review

    /// An idea in review stays in the record once approved and once
    /// rejected, with how it stands, and the record survives a new store on
    /// the same suite (the app's next launch). ``PendingIdeaStore`` would have
    /// forgotten both.
    @MainActor
    func testTheRecordKeepsAnIdeaThroughApprovalAndRejection() {
        let defaults = isolatedDefaults()
        let store = SentIdeaStore(defaults: defaults)
        store.record(idea("approved-1"), pending: true)
        store.record(idea("rejected-1"), pending: true)
        XCTAssertEqual(store.shown.map(\.review), [.inReview, .inReview])

        store.update(reviews: ["approved-1": .approved, "rejected-1": .gone])
        store.update(published: [idea("approved-1", title: "Approved", status: .planned, votes: 7)])

        let reopened = SentIdeaStore(defaults: defaults)
        XCTAssertEqual(reopened.shown.map(\.id), ["rejected-1", "approved-1"])
        let approved = reopened.shown.first { $0.id == "approved-1" }
        XCTAssertEqual(approved?.review, .published)
        XCTAssertEqual(approved?.status, .planned)
        XCTAssertEqual(approved?.voteCount, 7)
        XCTAssertEqual(reopened.shown.first { $0.id == "rejected-1" }?.review, .notPublished)
    }

    /// Sent from the board: in review when the server says `pending`, public
    /// otherwise; and once the board learns it is approved, the board's own
    /// "In review" store forgets it while the record keeps it.
    @MainActor
    func testTheBoardRecordsWhatItSendsAndTheRecordOutlivesItsReview() async {
        let sentIdeas = SentIdeaStore(defaults: nil)
        let pendingIdeas = PendingIdeaStore(defaults: nil)
        let board = FeedbackListVM(client: makeClient(), anonymousID: "anon-1",
                                   pendingIdeas: pendingIdeas, sentIdeas: sentIdeas)
        state.enqueue(.json(statusCode: 201, string: #"""
        { "idea": { "id": "new-1", "title": "Widgets", "description": "On the lock screen", "status": "open",
          "vote_count": 0, "comment_count": 0, "created_at": "2026-10-27T10:00:00.000Z", "topic": null }, "pending": true }
        """#))
        state.enqueue(.json(statusCode: 201, string: #"""
        { "idea": { "id": "new-2", "title": "Templates", "description": null, "status": "open",
          "vote_count": 1, "comment_count": 0, "created_at": "2026-10-27T10:00:00.000Z", "topic": null } }
        """#))

        await board.submitIdea(title: "Widgets", description: "On the lock screen", email: nil)
        await board.submitIdea(title: "Templates", description: nil, email: nil)

        XCTAssertEqual(sentIdeas.shown.map(\.id), ["new-2", "new-1"])
        XCTAssertEqual(sentIdeas.shown.map(\.review), [.published, .inReview])
        XCTAssertEqual(sentIdeas.shown.first?.voteCount, 1)
        XCTAssertNil(sentIdeas.shown.first { $0.id == "new-1" }.flatMap(\.voteCount), "nothing invented for an idea in review")

        // The board opens again: the idea in review was approved.
        state.enqueue(ideasPage([("other", "open", 3)]))
        state.enqueue(.json(statusCode: 200, string: #"{ "votes": {} }"#))
        // "Notifications" (0.4.0) asks by id about the published idea it
        // follows and the page did not list; the one in review is not asked.
        state.enqueue(ideasPage([("new-2", "open", 1)]))
        state.enqueue(statuses([("new-1", "approved")]))
        await board.loadInitial()

        XCTAssertTrue(pendingIdeas.active().isEmpty, "the board's In review store forgets it, as in 0.3.0")
        XCTAssertEqual(sentIdeas.shown.map(\.id), ["new-2", "new-1"], "the record keeps it")
    }

    /// The record keeps the newest 100 ideas.
    @MainActor
    func testTheRecordKeepsTheNewestHundred() {
        let store = SentIdeaStore(defaults: nil)
        for index in 0..<105 {
            store.record(idea("idea-\(index)"), pending: true)
        }
        XCTAssertEqual(store.ids.count, SentIdeaStore.capacity)
        XCTAssertEqual(store.ids.first, "idea-104")
        XCTAssertEqual(store.ids.last, "idea-5")
    }

    // MARK: - The screen asks 20 ids at a time

    /// 45 ideas go out in three batches, 20, 20 and 5, newest first, each
    /// first as `GET /ideas?ids=`; `GET /ideas/status` asks only about the ids
    /// a batch left out, and not at all for a batch whose ideas are all
    /// public. Every request carries 20 ids at most.
    @MainActor
    func testIdsGoOutInBatchesOfTwentyAtMost() async throws {
        let store = SentIdeaStore(defaults: nil)
        let ids = (0..<45).map { "idea-\($0)" }
        for id in ids { store.record(idea(id), pending: true) }
        let newestFirst = Array(ids.reversed())
        let batches = newestFirst.fzBatches(of: 20)

        // Batch 1: all public. Batch 2: one public, the rest unlisted.
        // Batch 3: none public.
        state.enqueue(ideasPage(batches[0].map { ($0, "open", 2) }))
        state.enqueue(ideasPage([(batches[1][0], "planned", 9)]))
        state.enqueue(statuses(batches[1].dropFirst().map { ($0, "pending") }))
        state.enqueue(ideasPage([]))
        state.enqueue(statuses(batches[2].map { ($0, "gone") }))

        let screen = makeScreen(store)
        await screen.load()

        XCTAssertEqual(sent, ["GET /ideas", "GET /ideas", "GET /ideas/status", "GET /ideas", "GET /ideas/status"])
        let lists = requests(to: "/ideas")
        XCTAssertEqual(lists.map { askedIDs($0) }, batches)
        let statusRequests = requests(to: "/ideas/status")
        XCTAssertEqual(statusRequests.map { askedIDs($0) }, [Array(batches[1].dropFirst()), batches[2]])
        XCTAssertTrue(state.capturedRequests.allSatisfy { askedIDs($0).count <= 20 })
        let query = try XCTUnwrap(lists.first?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems)
        XCTAssertEqual(query.first { $0.name == "page" }?.value, "1")
        XCTAssertEqual(query.first { $0.name == "per_page" }?.value, "20")

        XCTAssertEqual(screen.ideas.count, 45)
        XCTAssertEqual(screen.ideas.filter { $0.review == .published }.count, 21)
        XCTAssertEqual(screen.ideas.filter { $0.review == .inReview }.count, 19)
        XCTAssertEqual(screen.ideas.filter { $0.review == .notPublished }.count, 5)
        XCTAssertFalse(screen.loadFailed)
    }

    /// A device that sent nothing sends nothing, and shows its empty state at
    /// once.
    @MainActor
    func testNothingSentAsksNothing() async {
        let screen = makeScreen(SentIdeaStore(defaults: nil))
        XCTAssertTrue(screen.showsEmptyState)
        await screen.load()
        XCTAssertEqual(state.requestCount, 0)
        XCTAssertTrue(screen.showsEmptyState)
    }

    // MARK: - Only the ideas asked about

    /// An older server ignores `ids` and answers its first page: the client
    /// keeps only the ideas asked about, comparing ids without case, and the
    /// record gains none of the others.
    @MainActor
    func testAResponseWithIdeasNobodyAskedForIsFiltered() async throws {
        state.enqueue(ideasPage([("someone-else", "open", 40), ("mine-1", "open", 58), ("another", "shipped", 12)]))
        let rows = try await makeClient().ideas(ids: ["MINE-1", "mine-2"])
        XCTAssertEqual(rows.map(\.id), ["mine-1"])

        let store = SentIdeaStore(defaults: nil)
        store.record(idea("mine-2", title: "Mine 2"), pending: true)
        store.record(idea("mine-1", title: "Mine 1"), pending: true)
        state.enqueue(ideasPage([("someone-else", "open", 40), ("mine-1", "open", 58)]))
        state.enqueue(statuses([("mine-2", "pending")]))

        let screen = makeScreen(store)
        await screen.load()

        XCTAssertEqual(screen.ideas.map(\.id), ["mine-1", "mine-2"])
        XCTAssertEqual(store.ids, ["mine-1", "mine-2"], "no idea nobody asked about joins the record")
        XCTAssertEqual(screen.ideas.first?.voteCount, 58)
        XCTAssertEqual(askedIDs(try XCTUnwrap(requests(to: "/ideas/status").first)), ["mine-2"])
    }

    // MARK: - Labels

    /// Each state says what the design says, with what the server knows: when
    /// an idea in review was sent; "Published · 58 votes" and the board's
    /// status for a public one (no status while the host hides the badges);
    /// "Not published" and that we decided not to put it on the board for one
    /// that never was public, or that we took it down for one that was.
    @MainActor
    func testEachStateMapsToTheRightLabel() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        let locale = Locale(identifier: "en_US")
        let now = Date(timeIntervalSince1970: 1_793_700_000) // 2026-11-03, 11:00 in Madrid
        func label(_ idea: SentIdea, showsStatus: Bool = true) -> FZMyIdeaLabel {
            FZMyIdeaLabel.label(for: idea, now: now, calendar: calendar, locale: locale, showsStatus: showsStatus)
        }
        func sent(_ secondsAgo: TimeInterval) -> SentIdea {
            SentIdea(id: "a", title: "A", sentAt: now.addingTimeInterval(-secondsAgo), review: .inReview)
        }

        XCTAssertEqual(label(sent(60)), FZMyIdeaLabel(detail: FZStrings.string("feedzzie.myIdeas.sent.today"), badge: .inReview))
        XCTAssertEqual(label(sent(86_400)).detail, FZStrings.string("feedzzie.myIdeas.sent.yesterday"))
        let lastWeek = label(sent(6 * 86_400)).detail
        XCTAssertEqual(lastWeek, FZStrings.format("feedzzie.myIdeas.sent.date", "Oct 28"))
        XCTAssertEqual(label(sent(400 * 86_400)).detail, FZStrings.format("feedzzie.myIdeas.sent.date", "Sep 29, 2025"))

        let published = SentIdea(id: "b", title: "B", sentAt: now, review: .published, status: .open, voteCount: 58, wasPublished: true)
        XCTAssertEqual(label(published), FZMyIdeaLabel(
            detail: "\(FZStrings.string("feedzzie.myIdeas.published")) · \(FZStrings.format("feedzzie.vote.count", 58))",
            badge: .status(.open)
        ))
        XCTAssertNil(label(published, showsStatus: false).badge, "the host hides the status badges")
        let approvedUnlisted = SentIdea(id: "c", title: "C", sentAt: now, review: .published)
        XCTAssertEqual(label(approvedUnlisted), FZMyIdeaLabel(detail: FZStrings.string("feedzzie.myIdeas.published"), badge: nil))

        let rejected = SentIdea(id: "d", title: "D", sentAt: now, review: .notPublished)
        XCTAssertEqual(label(rejected), FZMyIdeaLabel(detail: FZStrings.string("feedzzie.myIdeas.notPublished.detail"), badge: .notPublished))
        var takenDown = rejected
        takenDown.wasPublished = true
        XCTAssertEqual(label(takenDown), FZMyIdeaLabel(detail: FZStrings.string("feedzzie.myIdeas.removed.detail"), badge: .notPublished))
    }

    /// In English and Spanish the rows say what the design's rows say; the
    /// Spanish uses tú.
    func testTheRowsReadAsTheDesign() throws {
        func value(_ key: String, _ language: String) throws -> String {
            let path = try XCTUnwrap(Bundle.module.path(forResource: language, ofType: "lproj"))
            return try XCTUnwrap(Bundle(path: path)).localizedString(forKey: key, value: nil, table: nil)
        }
        XCTAssertEqual(try value("feedzzie.myIdeas.title", "es"), "Mis ideas")
        XCTAssertEqual(try value("feedzzie.myIdeas.intro.phone", "es"),
                       "Lo que enviaste desde este iPhone, también lo que aún espera revisión.")
        XCTAssertEqual(try value("feedzzie.myIdeas.sent.today", "es"), "Enviada hoy")
        XCTAssertEqual(try value("feedzzie.myIdeas.published", "es"), "Publicada")
        XCTAssertEqual(try value("feedzzie.myIdeas.notPublished", "es"), "No publicada")
        XCTAssertEqual(try value("feedzzie.myIdeas.empty.title", "es"), "Sin ideas todavía")
        XCTAssertEqual(try value("feedzzie.myIdeas.title", "en"), "My ideas")
        let voseo = try NSRegularExpression(pattern: #"\b(vos|tenés|podés|querés|enviás|mirá|decime)\b"#, options: .caseInsensitive)
        for key in ["intro.phone", "intro.pad", "intro.device", "empty.message", "notPublished.detail", "removed.detail"] {
            let text = try value("feedzzie.myIdeas.\(key)", "es")
            XCTAssertEqual(voseo.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)), 0, text)
        }
    }

    /// "Not published" reads on its fill, and the screen's secondary text on
    /// the page and on the card, on the screen and in a sheet, in light and
    /// in dark: 4.5:1 at least.
    func testTheSecondaryInkReadsOnEveryGroupedSurface() {
        let colors = FZPalette.notPublished
        XCTAssertGreaterThanOrEqual(colors.lightInk.contrastRatio(with: colors.lightFill), 4.5)
        XCTAssertGreaterThanOrEqual(colors.darkInk.contrastRatio(with: colors.darkFill), 4.5)
        // systemGroupedBackground and secondarySystemGroupedBackground, base and elevated.
        let light = [0xF2F2F7, 0xFFFFFF].map { FZRGB(rgb: $0) }
        let dark = [0x000000, 0x1C1C1E, 0x2C2C2E].map { FZRGB(rgb: $0) }
        for surface in light {
            XCTAssertGreaterThanOrEqual(FZPalette.secondaryInkLight.contrastRatio(with: surface), 4.5, "\(surface)")
            XCTAssertGreaterThanOrEqual(colors.lightInk.contrastRatio(with: surface), 4.5, "\(surface)")
        }
        for surface in dark {
            XCTAssertGreaterThanOrEqual(FZPalette.secondaryInkDark.contrastRatio(with: surface), 4.5, "\(surface)")
            XCTAssertGreaterThanOrEqual(colors.darkInk.contrastRatio(with: surface), 4.5, "\(surface)")
        }
    }

    // MARK: - Upgrading from 0.2.4 or 0.3.0

    /// A device that ran 0.2.4 or 0.3.0 has no record: it starts from what
    /// they kept, by their keys, and leaves those keys as they were. The idea
    /// in review shows at once with its title and date; the ids kept without
    /// a title show once the server lists them as public, with the board's
    /// title, and those it says are gone are forgotten.
    @MainActor
    func testAnUpgradedDeviceKeepsItsIdeasInReviewAndFindsItsPublicOnes() async throws {
        let defaults = isolatedDefaults()
        let pendingJSON = Data(#"[{"id":"idea-1","title":"Widgets","description":"On the lock screen","submittedAt":815000000}]"#.utf8)
        defaults.set(pendingJSON, forKey: "com.feedzzie.sdk.pendingIdeas")
        defaults.set(["idea-1", "idea-public", "idea-gone"], forKey: "com.feedzzie.sdk.ownIdeaIDs")

        let store = SentIdeaStore(defaults: defaults)

        XCTAssertEqual(store.shown.map(\.id), ["idea-1"])
        XCTAssertEqual(store.shown.first?.title, "Widgets")
        XCTAssertEqual(store.shown.first?.review, .inReview)
        XCTAssertEqual(store.shown.first?.sentAt, Date(timeIntervalSinceReferenceDate: 815_000_000))
        XCTAssertEqual(store.ids, ["idea-1", "idea-gone", "idea-public"])
        XCTAssertEqual(defaults.data(forKey: "com.feedzzie.sdk.pendingIdeas"), pendingJSON, "0.3.0's key is left as it was")
        let board = PendingIdeaStore(defaults: defaults, now: { Date(timeIntervalSinceReferenceDate: 815_000_100) })
        XCTAssertEqual(board.active().map(\.id), ["idea-1"], "the board still shows it In review")

        state.enqueue(ideasPage([("idea-public", "planned", 12)]))
        state.enqueue(statuses([("idea-1", "pending"), ("idea-gone", "gone")]))
        let screen = makeScreen(store)
        await screen.load()

        // Sent on 2026-10-29, after the public idea was created (2026-10-20).
        XCTAssertEqual(screen.ideas.map(\.id), ["idea-1", "idea-public"])
        XCTAssertEqual(screen.ideas.first?.review, .inReview)
        let found = try XCTUnwrap(screen.ideas.last)
        XCTAssertEqual(found.title, "Board idea-public")
        XCTAssertEqual(found.review, .published)
        XCTAssertEqual(found.status, .planned)
        XCTAssertEqual(found.voteCount, 12)
        XCTAssertEqual(found.sentAt, ISO8601DateFormatter().date(from: "2026-10-20T10:00:00Z"), "dated by the server's created_at")
        XCTAssertEqual(store.ids, ["idea-1", "idea-public"], "the gone id without a title is forgotten")
        XCTAssertEqual(SentIdeaStore(defaults: defaults).ids, ["idea-1", "idea-public"], "and the next launch reads the record")
    }

    /// A device whose only ideas are ids kept without a title does not say
    /// "No ideas yet" before the server answers; it does once the server says
    /// none of them is public.
    @MainActor
    func testIdsWithoutATitleWaitForTheServerBeforeTheEmptyState() async {
        let defaults = isolatedDefaults()
        defaults.set(["idea-gone"], forKey: "com.feedzzie.sdk.ownIdeaIDs")
        let screen = makeScreen(SentIdeaStore(defaults: defaults))
        XCTAssertTrue(screen.ideas.isEmpty)
        XCTAssertFalse(screen.showsEmptyState, "the screen waits for the server")

        state.enqueue(ideasPage([]))
        state.enqueue(statuses([("idea-gone", "gone")]))
        await screen.load()

        XCTAssertTrue(screen.showsEmptyState)
        XCTAssertEqual(state.requestCount, 2)
    }

    // MARK: - Failures and the wait between loads

    /// A load that fails keeps the rows as the record had them, says so,
    /// and shows no alert; the load after it ("Try again", a pull) is sent at
    /// once.
    @MainActor
    func testAFailedLoadKeepsTheRows() async {
        let clock = TestClock()
        let store = SentIdeaStore(defaults: nil, clock: { clock.now })
        store.record(idea("a"), pending: true)
        let screen = makeScreen(store)
        state.enqueue(.json(statusCode: 503, string: #"{"error":"down"}"#))

        await screen.load()

        XCTAssertEqual(screen.ideas.map(\.id), ["a"])
        XCTAssertEqual(screen.ideas.first?.review, .inReview)
        XCTAssertTrue(screen.loadFailed)

        state.enqueue(ideasPage([("a", "open", 1)]))
        await screen.load()
        XCTAssertEqual(state.requestCount, 2)
        XCTAssertFalse(screen.loadFailed)
        XCTAssertEqual(screen.ideas.first?.review, .published)
    }

    /// A first load that fails on a device whose only ideas are ids kept
    /// without a title (upgraded from 0.3.0, and offline) does not say "No
    /// ideas yet": the record is not empty and the server has not answered.
    /// Nor does a spinner stay once nothing is loading: only the notice shows,
    /// and its "Try again" asks at once, and the idea shows.
    @MainActor
    func testAFailedFirstLoadWithIdeasInTheRecordShowsNoEmptyState() async {
        let defaults = isolatedDefaults()
        defaults.set(["idea-public"], forKey: "com.feedzzie.sdk.ownIdeaIDs")
        let screen = makeScreen(SentIdeaStore(defaults: defaults))
        state.enqueue(.json(statusCode: 503, string: #"{"error":"down"}"#))

        await screen.load()

        XCTAssertTrue(screen.loadFailed, "the notice with its Try again shows")
        XCTAssertTrue(screen.ideas.isEmpty)
        XCTAssertFalse(screen.showsEmptyState, "the device did send an idea")
        XCTAssertFalse(screen.showsSpinner, "no spinner once nothing is loading")

        state.enqueue(ideasPage([("idea-public", "open", 3)]))
        await screen.load()
        XCTAssertEqual(state.requestCount, 2)
        XCTAssertFalse(screen.loadFailed)
        XCTAssertFalse(screen.showsSpinner)
        XCTAssertEqual(screen.ideas.map(\.id), ["idea-public"])
    }

    /// With up to 20 ideas to ask about the wait is ten seconds, as the
    /// board's: within it a pull and the screen opened again send nothing,
    /// and the screen opened again shows what the record has; ten seconds
    /// after the load, a pull loads again.
    @MainActor
    func testOneBatchWaitsTenSecondsForAPullAndForOpeningAgain() async {
        let clock = TestClock()
        let store = SentIdeaStore(defaults: nil, clock: { clock.now })
        store.record(idea("a"), pending: true)
        let screen = makeScreen(store)
        state.enqueue(ideasPage([("a", "open", 1)]))
        await screen.load()
        let afterLoad = state.requestCount

        clock.advance(.milliseconds(9_999))
        await screen.load()
        let reopened = makeScreen(store)
        await reopened.load()
        XCTAssertEqual(state.requestCount, afterLoad, "the pull and the screen opened again send nothing")
        XCTAssertEqual(reopened.ideas.map(\.voteCount), [1], "the screen opened again shows what the record has")

        clock.advance(.milliseconds(1))
        state.enqueue(ideasPage([("a", "open", 2)]))
        await screen.load()
        XCTAssertEqual(state.requestCount, afterLoad + 1)
        XCTAssertEqual(screen.ideas.first?.voteCount, 2)
    }

    /// Waits until `screen`'s load has started, without letting it end.
    @MainActor
    private func waitUntilLoading(_ screen: MyIdeasVM) async {
        var turns = 0
        while !screen.isLoading && turns < 1_000 {
            await Task.yield()
            turns += 1
        }
        XCTAssertTrue(screen.isLoading, "the first screen's load runs")
    }

    /// One load at a time on a record: a screen opened while another
    /// screen's load runs waits for it and takes what it left, so the two
    /// send the requests of one load only.
    @MainActor
    func testASecondScreenOpenedWhileTheFirstLoadsSendsNothingMore() async {
        let store = SentIdeaStore(defaults: nil)
        store.record(idea("public-1"), pending: true)
        store.record(idea("review-1"), pending: true)
        state.enqueue(ideasPage([("public-1", "open", 4)]))
        state.enqueue(statuses([("review-1", "pending")]))
        let first = makeScreen(store)
        let second = makeScreen(store)

        let opening = Task { await first.load() }
        await waitUntilLoading(first)
        await second.load()
        await opening.value

        XCTAssertEqual(sent, ["GET /ideas", "GET /ideas/status"])
        for screen in [first, second] {
            XCTAssertEqual(screen.ideas.map(\.review), [.inReview, .published])
            XCTAssertEqual(screen.ideas.last?.voteCount, 4)
            XCTAssertFalse(screen.isLoading)
            XCTAssertFalse(screen.loadFailed)
        }
    }

    /// A screen that waited for another screen's load that failed says so
    /// too and sends nothing of its own; its "Try again" asks at once.
    @MainActor
    func testAScreenThatWaitedForAFailedLoadShowsTheFailure() async {
        let store = SentIdeaStore(defaults: nil)
        store.record(idea("a"), pending: true)
        state.enqueue(.json(statusCode: 503, string: #"{"error":"down"}"#))
        let first = makeScreen(store)
        let second = makeScreen(store)

        let opening = Task { await first.load() }
        await waitUntilLoading(first)
        await second.load()
        await opening.value

        XCTAssertEqual(state.requestCount, 1)
        XCTAssertTrue(first.loadFailed)
        XCTAssertTrue(second.loadFailed)

        state.enqueue(ideasPage([("a", "open", 1)]))
        await second.load()
        XCTAssertEqual(state.requestCount, 2)
        XCTAssertFalse(second.loadFailed)
        XCTAssertEqual(second.ideas.first?.review, .published)
    }

    /// A full record, 100 ideas all in review, is the costliest load: 5
    /// batches of 20, each a `GET /ideas?ids=` that lists none and a
    /// `GET /ideas/status`, 10 reads. The wait after it is 50 seconds, for a
    /// pull and for the screen opened again, which shows the record and sends
    /// nothing. So one person gets at most 12 reads a minute through "My
    /// ideas", no more than the 18 of the board's worst case
    /// (``FZRefreshCooldown/interval``).
    @MainActor
    func testAFullRecordCostsTenReadsAtMostAndWaitsFiftySeconds() async {
        let clock = TestClock()
        let store = SentIdeaStore(defaults: nil, clock: { clock.now })
        for index in 0..<SentIdeaStore.capacity {
            store.record(idea("idea-\(index)"), pending: true)
        }
        func answerEveryBatch() {
            for batch in store.ids.fzBatches(of: 20) {
                state.enqueue(ideasPage([]))
                state.enqueue(statuses(batch.map { ($0, "pending") }))
            }
        }
        answerEveryBatch()
        let screen = makeScreen(store)

        await screen.load()

        let reads = state.requestCount
        XCTAssertEqual(reads, 10)
        XCTAssertEqual(sent, Array(repeating: ["GET /ideas", "GET /ideas/status"], count: 5).flatMap { $0 })
        XCTAssertTrue(state.capturedRequests.allSatisfy { askedIDs($0).count <= 20 })

        clock.advance(.milliseconds(49_999))
        await screen.load()
        let reopened = makeScreen(store)
        await reopened.load()
        XCTAssertEqual(state.requestCount, reads, "the pull and the screen opened again send nothing")
        XCTAssertEqual(reopened.ideas.count, 100, "the screen opened again shows what the record has")
        XCTAssertFalse(reopened.showsEmptyState)

        clock.advance(.milliseconds(1))
        answerEveryBatch()
        await reopened.load()
        XCTAssertEqual(state.requestCount, 2 * reads)

        let readsPerMinute = Double(reads) * 60 / 50
        XCTAssertLessThanOrEqual(readsPerMinute, 18)
    }

    /// An idea not published, never public or taken down, is in a final
    /// state: the next load asks only about the ideas in review or public,
    /// and a record whose ideas are all not published sends nothing.
    @MainActor
    func testIdeasNotPublishedAreNotAskedAgain() async {
        let clock = TestClock()
        let store = SentIdeaStore(defaults: nil, clock: { clock.now })
        store.record(idea("public-1"), pending: true)
        store.record(idea("review-1"), pending: true)
        store.record(idea("rejected-1"), pending: true)
        store.record(idea("taken-down-1"), pending: false)
        state.enqueue(ideasPage([("public-1", "open", 1)]))
        state.enqueue(statuses([("taken-down-1", "gone"), ("rejected-1", "gone"), ("review-1", "pending")]))
        let screen = makeScreen(store)
        await screen.load()
        XCTAssertEqual(screen.ideas.filter { $0.review == .notPublished }.map(\.id), ["taken-down-1", "rejected-1"])

        clock.advance(.seconds(10))
        state.enqueue(ideasPage([("public-1", "open", 2)]))
        state.enqueue(statuses([("review-1", "pending")]))
        await screen.load()

        XCTAssertEqual(requests(to: "/ideas").map { askedIDs($0) }, [
            ["taken-down-1", "rejected-1", "review-1", "public-1"],
            ["review-1", "public-1"],
        ])
        XCTAssertEqual(requests(to: "/ideas/status").map { askedIDs($0) }, [
            ["taken-down-1", "rejected-1", "review-1"],
            ["review-1"],
        ])
        XCTAssertEqual(screen.ideas.count, 4)

        let finished = SentIdeaStore(defaults: nil)
        finished.record(idea("gone-1"), pending: true)
        finished.update(reviews: ["gone-1": .gone])
        let before = state.requestCount
        let finishedScreen = makeScreen(finished)
        await finishedScreen.load()
        XCTAssertEqual(state.requestCount, before)
        XCTAssertEqual(finishedScreen.ideas.map(\.review), [.notPublished])
        XCTAssertFalse(finishedScreen.showsEmptyState)
    }
}
