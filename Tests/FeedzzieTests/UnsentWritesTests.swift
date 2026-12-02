import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.3.4: a vote or an idea that gets no answer (its connection
/// fails, or a 5xx) is kept on the device and sent again later, at two
/// moments (the board's first page loads, `/config` answers), one re-send at
/// a time, oldest first, without ever being stored twice: the server keeps
/// one vote per idea and person, and every attempt of an idea carries the
/// same `Idempotency-Key`. Any other answer is handled as before.
final class UnsentWritesTests: XCTestCase {

    private var state: MockURLProtocolState!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
    }

    override func tearDown() {
        state.unregister()
        state = nil
        MainActor.assumeIsolated {
            Feedzzie.onEvent = nil
            Feedzzie.config = FeedzzieConfig()
            Feedzzie.theme = FeedzzieTheme()
            Feedzzie.reset()
        }
        super.tearDown()
    }

    // MARK: - Helpers

    @MainActor
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_794_000_000)
    }

    /// The events the SDK emitted.
    private final class Events: @unchecked Sendable {
        private let lock = NSLock()
        private var _all: [Feedzzie.Event] = []
        var all: [Feedzzie.Event] { lock.withLock { _all } }
        func append(_ event: Feedzzie.Event) { lock.withLock { _all.append(event) } }
    }

    @MainActor
    private func recordEvents() -> Events {
        let events = Events()
        Feedzzie.onEvent = { events.append($0) }
        return events
    }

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
    private func makeRecords() -> FZIdeaRecords {
        FZIdeaRecords(
            moderation: BoardModerationStore(defaults: nil),
            sent: SentIdeaStore(defaults: nil),
            pending: PendingIdeaStore(defaults: nil)
        )
    }

    @MainActor
    private func makeVM(
        unsent: UnsentWritesStore,
        records: FZIdeaRecords? = nil,
        copy: BoardCopyStore? = nil
    ) -> FeedbackListVM {
        let records = records ?? makeRecords()
        return FeedbackListVM(
            client: makeClient(),
            anonymousID: "anon-1",
            moderation: records.moderation,
            pendingIdeas: records.pending,
            sentIdeas: records.sent,
            boardCopy: copy,
            unsent: unsent
        )
    }

    private func page(_ votes: [String: Int]) -> MockResponse {
        let list = votes.sorted { $0.key < $1.key }.map {
            #"""
            { "id": "\#($0.key)", "title": "Idea \#($0.key)", "description": null, "status": "open",
              "vote_count": \#($0.value), "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z", "topic": null }
            """#
        }.joined(separator: ",")
        return .json(statusCode: 200, string: #"{ "ideas": [\#(list)], "total": \#(votes.count), "hasMore": false }"#)
    }

    private func votesBatch(_ votes: [String: Bool]) -> MockResponse {
        let body = votes.map { #""\#($0.key)": \#($0.value)"# }.joined(separator: ",")
        return .json(statusCode: 200, string: #"{ "votes": { \#(body) } }"#)
    }

    private let voteSaved = MockResponse.json(statusCode: 201, string: "{}")
    private let noAnswers: [(String, MockResponse)] = [
        ("lost connection", .failure(.networkConnectionLost)),
        ("timeout", .failure(.timedOut)),
        ("no connection", .failure(.notConnectedToInternet)),
        ("503", .json(statusCode: 503, string: #"{ "error": "down" }"#)),
    ]

    private func createdIdea(_ id: String, pending: Bool = false, status: Int = 201) -> MockResponse {
        .json(statusCode: status, string: #"""
        { "idea": { "id": "\#(id)", "title": "Dark mode", "description": null, "status": "open",
          "vote_count": 0, "comment_count": 0, "created_at": "2026-11-10T10:00:00.000Z", "topic": null },
          "pending": \#(pending) }
        """#)
    }

    private func requests(_ method: String, _ path: String) -> [URLRequest] {
        state.capturedRequests.filter { $0.httpMethod == method && $0.url?.path == path }
    }

    private func body(_ request: URLRequest) -> [String: Any] {
        request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    /// A board of idea "a" with 5 votes, not voted on by the person.
    @MainActor
    private func loadIdeaA(_ vm: FeedbackListVM) async {
        state.enqueue(page(["a": 5]))
        state.enqueue(votesBatch(["a": false]))
        await vm.loadInitial()
        state.reset()
    }

    // MARK: - A vote with no answer

    /// A vote that gets no answer stays cast, with no alert and no event, and
    /// waits on the device; it is sent once, never again at once.
    @MainActor
    func testAVoteWithNoAnswerStaysCastAndWaits() async {
        for (name, failure) in noAnswers {
            let unsent = UnsentWritesStore(defaults: nil)
            let vm = makeVM(unsent: unsent)
            await loadIdeaA(vm)
            let events = recordEvents()

            state.enqueue(failure)
            await vm.toggleVote(vm.ideas[0])

            XCTAssertTrue(vm.hasVoted(vm.ideas[0]), name)
            XCTAssertEqual(vm.ideas[0].voteCount, 6, name)
            XCTAssertNil(vm.errorMessage, "\(name): no alert")
            XCTAssertEqual(unsent.vote(for: "a")?.voted, true, name)
            XCTAssertEqual(state.requestCount, 1, "\(name): not sent again at once")
            XCTAssertTrue(events.all.isEmpty, "\(name): no event before the server confirms")
        }
    }

    /// A vote removed that gets no answer stays removed and waits too.
    @MainActor
    func testAVoteRemovedWithNoAnswerWaits() async {
        let unsent = UnsentWritesStore(defaults: nil)
        let vm = makeVM(unsent: unsent)
        state.enqueue(page(["a": 5]))
        state.enqueue(votesBatch(["a": true]))
        await vm.loadInitial()

        state.enqueue(.failure(.timedOut))
        await vm.toggleVote(vm.ideas[0])

        XCTAssertFalse(vm.hasVoted(vm.ideas[0]))
        XCTAssertEqual(vm.ideas[0].voteCount, 4)
        XCTAssertEqual(unsent.vote(for: "a")?.voted, false)
    }

    /// Any answer of the server is handled as before: a 403 or a 429 rolls
    /// the vote back with the alert, and nothing waits.
    @MainActor
    func testAVoteTheServerAnsweredIsHandledAsBefore() async {
        for refusal in [MockResponse.json(statusCode: 403, string: #"{ "error": "No" }"#), MockResponse(statusCode: 429)] {
            let unsent = UnsentWritesStore(defaults: nil)
            let vm = makeVM(unsent: unsent)
            await loadIdeaA(vm)

            state.enqueue(refusal)
            await vm.toggleVote(vm.ideas[0])

            XCTAssertFalse(vm.hasVoted(vm.ideas[0]), "\(refusal.statusCode)")
            XCTAssertEqual(vm.ideas[0].voteCount, 5, "\(refusal.statusCode)")
            XCTAssertNotNil(vm.errorMessage, "\(refusal.statusCode)")
            XCTAssertNil(unsent.vote(for: "a"), "\(refusal.statusCode)")

            // While the same vote with no answer waits.
            state.enqueue(.failure(.timedOut))
            await vm.toggleVote(vm.ideas[0])
            XCTAssertEqual(unsent.vote(for: "a")?.voted, true, "\(refusal.statusCode): no answer waits")
        }
    }

    // MARK: - A vote sent again by the board

    /// After the board's page loads, a vote waiting for one of its ideas is
    /// sent as a tap: drawn, then confirmed, with its event.
    @MainActor
    func testTheBoardSendsAWaitingVoteAgainAfterItsPageLoads() async {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveVote(ideaID: "a", voted: true)
        let vm = makeVM(unsent: unsent)
        let events = recordEvents()
        state.enqueue(page(["a": 5]))
        state.enqueue(votesBatch(["a": false]))
        state.enqueue(voteSaved)

        await vm.loadInitial()

        XCTAssertEqual(requests("POST", "/api/widget/votes").count, 1)
        XCTAssertEqual(requests("POST", "/api/widget/votes").first.map(body)?["idea_id"] as? String, "a")
        XCTAssertTrue(vm.hasVoted(vm.ideas[0]))
        XCTAssertEqual(vm.ideas[0].voteCount, 6)
        XCTAssertNil(unsent.vote(for: "a"))
        XCTAssertEqual(events.all, [.voted(ideaID: "a")])
        XCTAssertNil(vm.errorMessage)
    }

    /// A 409 says the server had the vote already: the count is not counted
    /// twice, and the vote stays cast.
    @MainActor
    func testA409OnAVoteSentAgainDoesNotCountItTwice() async {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveVote(ideaID: "a", voted: true)
        let vm = makeVM(unsent: unsent)
        state.enqueue(page(["a": 6]))
        state.enqueue(votesBatch([:]))
        state.enqueue(.json(statusCode: 409, string: #"{ "error": "Already voted" }"#))

        await vm.loadInitial()

        XCTAssertTrue(vm.hasVoted(vm.ideas[0]))
        XCTAssertEqual(vm.ideas[0].voteCount, 6, "the server's count, not one more")
        XCTAssertNil(unsent.vote(for: "a"))
        XCTAssertNil(vm.errorMessage)
    }

    /// When the page's flags say the server has the vote, nothing is sent.
    @MainActor
    func testAVoteTheServerAlreadyHasIsNotSent() async {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveVote(ideaID: "a", voted: true)
        let vm = makeVM(unsent: unsent)
        state.enqueue(page(["a": 6]))
        state.enqueue(votesBatch(["a": true]))
        XCTAssertNotNil(unsent.vote(for: "a"), "it waits")
        let events = recordEvents()

        await vm.loadInitial()

        XCTAssertTrue(requests("POST", "/api/widget/votes").isEmpty)
        XCTAssertEqual(vm.ideas[0].voteCount, 6)
        XCTAssertNil(unsent.vote(for: "a"))
        XCTAssertEqual(events.all, [.voted(ideaID: "a")], "confirmed: the server had it")
    }

    /// A vote removed is sent as `DELETE`; a 404 says the server had none,
    /// which is what the person wants.
    @MainActor
    func testAVoteRemovedIsSentAsADeleteAndA404IsDone() async {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveVote(ideaID: "a", voted: false)
        let vm = makeVM(unsent: unsent)
        state.enqueue(page(["a": 5]))
        state.enqueue(votesBatch([:]))
        state.enqueue(.json(statusCode: 404, string: #"{ "error": "No vote" }"#))

        await vm.loadInitial()

        XCTAssertEqual(requests("DELETE", "/api/widget/votes").count, 1)
        XCTAssertFalse(vm.hasVoted(vm.ideas[0]))
        XCTAssertEqual(vm.ideas[0].voteCount, 5)
        XCTAssertNil(unsent.vote(for: "a"))
    }

    /// Any other answer forgets the vote and rolls it back, with no alert:
    /// the person did not just tap.
    @MainActor
    func testAnotherAnswerForgetsTheVoteWithNoAlert() async {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveVote(ideaID: "a", voted: true)
        let vm = makeVM(unsent: unsent)
        state.enqueue(page(["a": 5]))
        state.enqueue(votesBatch(["a": false]))
        state.enqueue(.json(statusCode: 403, string: #"{ "error": "Votes are off" }"#))
        XCTAssertNotNil(unsent.vote(for: "a"), "it waits")

        await vm.loadInitial()

        XCTAssertEqual(requests("POST", "/api/widget/votes").count, 1, "sent again")
        XCTAssertFalse(vm.hasVoted(vm.ideas[0]))
        XCTAssertEqual(vm.ideas[0].voteCount, 5)
        XCTAssertNil(unsent.vote(for: "a"))
        XCTAssertNil(vm.errorMessage)
    }

    /// Still no answer: the vote stays drawn and waits; a pull that loads
    /// the page asks the server again and sends it then.
    @MainActor
    func testAVoteStillWithNoAnswerStaysDrawnAndIsSentOnTheNextLoad() async {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveVote(ideaID: "a", voted: true)
        let vm = makeVM(unsent: unsent)
        state.enqueue(page(["a": 5]))
        state.enqueue(votesBatch(["a": false]))
        state.enqueue(.failure(.timedOut))
        await vm.loadInitial()
        XCTAssertTrue(vm.hasVoted(vm.ideas[0]))
        XCTAssertEqual(vm.ideas[0].voteCount, 6)
        XCTAssertNotNil(unsent.vote(for: "a"))

        state.reset()
        state.enqueue(page(["a": 5]))
        state.enqueue(votesBatch(["a": false]))
        state.enqueue(voteSaved)
        await vm.loadInitial()

        XCTAssertEqual(requests("POST", "/api/widget/votes/batch").count, 1, "the drawn flag is asked again")
        XCTAssertEqual(requests("POST", "/api/widget/votes").count, 1, "sent, not taken as the server's")
        XCTAssertEqual(vm.ideas[0].voteCount, 6)
        XCTAssertNil(unsent.vote(for: "a"))
    }

    /// On the saved copy, a vote waiting is drawn on its row: the person
    /// cast it.
    @MainActor
    func testTheSavedCopyDrawsTheVotesWaiting() async {
        let unsent = UnsentWritesStore(defaults: nil)
        let copy = BoardCopyStore(defaults: nil)
        copy.save(
            [Idea(id: "a", title: "A", status: .open, voteCount: 5, commentCount: 0, createdAt: Date())],
            counts: nil,
            fingerprint: makeClient().boardFingerprint
        )
        unsent.saveVote(ideaID: "a", voted: true)
        let vm = makeVM(unsent: unsent, copy: copy)
        state.enqueue(.failure(.timedOut))

        await vm.loadInitial()

        XCTAssertNotNil(vm.savedCopyDate)
        XCTAssertTrue(vm.hasVoted(vm.ideas[0]))
        XCTAssertEqual(vm.ideas[0].voteCount, 6)
        XCTAssertEqual(state.requestCount, 1, "nothing sent on a load that failed")

        state.enqueue(.failure(.timedOut))
        await vm.retryLoad()
        XCTAssertTrue(vm.hasVoted(vm.ideas[0]), "a Try again that fails too keeps it drawn")
        XCTAssertEqual(vm.ideas[0].voteCount, 6, "drawn once, not lost nor counted twice")
    }

    /// A vote drawn by a tap that got no answer is sent when the board sends
    /// again, not taken for the server's: its flag is the board's own.
    @MainActor
    func testAVoteDrawnByATapIsSentNotTakenForTheServers() async {
        let unsent = UnsentWritesStore(defaults: nil)
        let vm = makeVM(unsent: unsent)
        await loadIdeaA(vm)
        state.enqueue(.failure(.networkConnectionLost))
        await vm.toggleVote(vm.ideas[0])
        XCTAssertEqual(vm.ideas[0].voteCount, 6)

        state.reset()
        state.enqueue(voteSaved)
        await unsent.resend(using: makeClient(), anonymousID: "anon-1", records: makeRecords(), board: vm)

        XCTAssertEqual(requests("POST", "/api/widget/votes").count, 1, "sent")
        XCTAssertEqual(vm.ideas[0].voteCount, 6, "drawn once, not twice")
        XCTAssertTrue(vm.hasVoted(vm.ideas[0]))
        XCTAssertNil(unsent.vote(for: "a"))
    }

    /// Polls `condition` for up to `timeout` seconds, 10 ms apart.
    @MainActor
    private func waitUntil(timeout: TimeInterval = 3, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    /// When `/config`'s re-send gives the server a vote of an idea after the
    /// board asked for its page, the board reads its page again, whether that
    /// re-send still runs when the board would send (it waits for it) or has
    /// ended: the count and the flag are the server's, the vote counted once.
    @MainActor
    func testABoardReadsItsPageAgainWhenConfigsResendGaveAVoteOfIt() async {
        // (the vote's wait, the votes batch's wait): the re-send still runs
        // when the board would send, or has ended by then.
        for (voteWait, batchWait) in [(0.4, 0.0), (0.1, 0.4)] {
            state.reset()
            let unsent = UnsentWritesStore(defaults: nil)
            unsent.saveVote(ideaID: "a", voted: true)
            state.respond { request in
                guard request.httpMethod == "POST" else { return nil }
                switch request.url?.path {
                case "/api/widget/votes":
                    Thread.sleep(forTimeInterval: voteWait)
                    return .json(statusCode: 201, string: "{}")
                case "/api/widget/votes/batch":
                    Thread.sleep(forTimeInterval: batchWait)
                    return nil
                default:
                    return nil
                }
            }
            let records = makeRecords()
            let client = makeClient()
            let configRun = Task { await unsent.resend(using: client, anonymousID: "anon-1", records: records) }
            await waitUntil { unsent.isResending }
            XCTAssertTrue(unsent.isResending, "the /config re-send runs")

            let vm = makeVM(unsent: unsent, records: records)
            state.enqueue(page(["a": 5]))
            state.enqueue(votesBatch(["a": false]))
            state.enqueue(page(["a": 6]))
            state.enqueue(votesBatch(["a": true]))
            await vm.loadInitial()
            await configRun.value

            let name = "vote \(voteWait) s, batch \(batchWait) s"
            XCTAssertEqual(requests("POST", "/api/widget/votes").count, 1, "\(name): sent once")
            XCTAssertEqual(requests("GET", "/api/widget/ideas").count, 2, "\(name): the page read again")
            XCTAssertEqual(vm.ideas[0].voteCount, 6, name)
            XCTAssertTrue(vm.hasVoted(vm.ideas[0]), name)
        }
    }

    /// The board's load ends before it sends again: a write that hangs never
    /// holds its next pages.
    @MainActor
    func testTheLoadEndsBeforeTheResend() async {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveVote(ideaID: "x", voted: true)
        state.respond { request in
            guard request.httpMethod == "POST", request.url?.path == "/api/widget/votes" else { return nil }
            Thread.sleep(forTimeInterval: 0.3)
            return .failure(.timedOut)
        }
        let vm = makeVM(unsent: unsent)
        state.enqueue(page(["a": 1]))
        state.enqueue(votesBatch([:]))
        let load = Task { await vm.loadInitial() }
        await waitUntil { unsent.isResending }

        XCTAssertTrue(unsent.isResending)
        XCTAssertFalse(vm.isLoadingInitial, "the page is loaded, and more can load")
        XCTAssertEqual(vm.ideas.map(\.id), ["a"])
        await load.value
    }

    /// A vote waiting for an idea of the second page is drawn there too.
    @MainActor
    func testAVoteWaitingIsDrawnOnTheNextPage() async {
        let unsent = UnsentWritesStore(defaults: nil)
        let vm = makeVM(unsent: unsent)
        state.enqueue(.json(statusCode: 200, string: #"""
        { "ideas": [{ "id": "a", "title": "A", "description": null, "status": "open", "vote_count": 1,
          "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z", "topic": null }], "total": 2, "hasMore": true }
        """#))
        state.enqueue(votesBatch([:]))
        await vm.loadInitial()
        unsent.saveVote(ideaID: "b", voted: true)

        state.enqueue(page(["b": 3]))
        state.enqueue(votesBatch(["b": false]))
        await vm.loadMore()

        let b = vm.ideas.first { $0.id == "b" }
        XCTAssertEqual(b.map(vm.hasVoted), true)
        XCTAssertEqual(b?.voteCount, 4)
    }

    // MARK: - Votes sent again without the board

    /// Without a board showing the idea, a vote is sent on its own: a 201 or
    /// a 409 is done, a `DELETE` answered 404 is done, another answer forgets
    /// it, and no answer or a 429 keeps it and stops the re-send.
    @MainActor
    func testAVoteSentAgainOnItsOwn() async {
        let cases: [(Bool, MockResponse, kept: Bool)] = [
            (true, voteSaved, false),
            (true, .json(statusCode: 409, string: "{}"), false),
            (false, .json(statusCode: 200, string: "{}"), false),
            (false, .json(statusCode: 404, string: "{}"), false),
            (true, .json(statusCode: 403, string: "{}"), false),
            (true, .json(statusCode: 400, string: "{}"), false),
            (true, .failure(.timedOut), true),
            (true, .json(statusCode: 503, string: "{}"), true),
            (true, MockResponse(statusCode: 429), true),
        ]
        let confirmed: Set<Int> = [201, 200, 409, 404]
        for (voted, answer, kept) in cases {
            state.reset()
            let events = recordEvents()
            let unsent = UnsentWritesStore(defaults: nil)
            unsent.saveVote(ideaID: "x", voted: voted)
            state.enqueue(answer)
            await unsent.resend(using: makeClient(), anonymousID: "anon-1", records: makeRecords())

            let name = "\(voted) \(answer.failure.map { "\($0)" } ?? "\(answer.statusCode)")"
            XCTAssertEqual(unsent.vote(for: "x") != nil, kept, name)
            XCTAssertEqual(requests(voted ? "POST" : "DELETE", "/api/widget/votes").count, 1, name)
            let isConfirmed = answer.failure == nil && confirmed.contains(answer.statusCode)
            let expected: [Feedzzie.Event] = isConfirmed ? [voted ? .voted(ideaID: "x") : .unvoted(ideaID: "x")] : []
            XCTAssertEqual(events.all, expected, "\(name): the event only when the server agrees")
        }
    }

    // MARK: - An idea with no answer

    /// An idea that gets no answer is kept with its key, title, description
    /// and email; the sheet may close, the board says it will be sent, and
    /// the agreement to the rules is kept. It is sent once.
    @MainActor
    func testAnIdeaWithNoAnswerIsKeptWithItsKey() async throws {
        for (name, failure) in noAnswers {
            state.reset()
            let unsent = UnsentWritesStore(defaults: nil)
            let records = makeRecords()
            let vm = makeVM(unsent: unsent, records: records)
            state.enqueue(failure)

            let outcome = await vm.submitIdea(
                title: " Dark mode ", description: "At night", email: "a@b.com",
                acceptingRulesVersion: 1, idempotencyKey: "KEY-1"
            )

            XCTAssertEqual(outcome, .savedToSend, name)
            XCTAssertNil(vm.errorMessage, "\(name): no alert")
            XCTAssertEqual(vm.pendingNotice, FZStrings.string("feedzzie.ideas.unsent"), name)
            let kept = try XCTUnwrap(unsent.ideas.first, name)
            XCTAssertEqual(kept.key, "KEY-1", name)
            XCTAssertEqual(kept.title, "Dark mode", name)
            XCTAssertEqual(kept.description, "At night", name)
            XCTAssertEqual(kept.email, "a@b.com", name)
            XCTAssertEqual(kept.state, .pending, name)
            XCTAssertEqual(records.moderation.acceptedRulesVersion, 1, "\(name): agreed when it was kept")
            XCTAssertTrue(records.sent.ideas.isEmpty, "\(name): not sent yet")
            XCTAssertEqual(requests("POST", "/api/widget/ideas").count, 1, "\(name): not sent again at once")
            XCTAssertEqual(
                requests("POST", "/api/widget/ideas").first?.value(forHTTPHeaderField: "Idempotency-Key"), "KEY-1", name
            )
        }
    }

    /// Every attempt of one draft carries its key: the person trying again
    /// after a 429 sends the same one. The public `submitIdea` sends one too.
    @MainActor
    func testEveryAttemptOfADraftCarriesTheSameKey() async {
        let vm = makeVM(unsent: UnsentWritesStore(defaults: nil))
        state.enqueue(MockResponse(statusCode: 429))
        let first = await vm.submitIdea(title: "A", description: nil, email: nil, acceptingRulesVersion: nil, idempotencyKey: "DRAFT")
        XCTAssertEqual(first, .failed)
        XCTAssertNotNil(vm.errorMessage, "a 429 is the server's answer: the alert, as before")
        state.enqueue(createdIdea("new-1"))
        let second = await vm.submitIdea(title: "A", description: nil, email: nil, acceptingRulesVersion: nil, idempotencyKey: "DRAFT")
        XCTAssertEqual(second, .sent(vm.ideas[0]))

        state.enqueue(createdIdea("new-2"))
        await vm.submitIdea(title: "B", description: nil, email: nil)

        let keys = requests("POST", "/api/widget/ideas").map { $0.value(forHTTPHeaderField: "Idempotency-Key") }
        XCTAssertEqual(keys.count, 3)
        XCTAssertEqual(keys[0], "DRAFT")
        XCTAssertEqual(keys[1], "DRAFT")
        XCTAssertNotNil(keys[2].flatMap(UUID.init(uuidString:)), "a UUID of its own")
        XCTAssertNotEqual(keys[2], "DRAFT")
    }

    /// The public `submitIdea` sends an idea waiting to be sent to its board
    /// with that idea's key: a form of the app's own that stays open on `nil`
    /// and is sent twice with no answer keeps one idea and one key, and once
    /// the server answers with that idea it is stored once and waits no more.
    /// Another description, or an idea waiting for another board, gets a key
    /// of its own.
    @MainActor
    func testThePublicSubmitSendsTheSameIdeaWaitingWithItsKey() async throws {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveIdea(key: "OTHER", title: "Dark mode", description: "At night", email: nil, fingerprint: "another board")
        let records = makeRecords()
        let vm = makeVM(unsent: unsent, records: records)
        let events = recordEvents()
        state.enqueueAll([.failure(.timedOut), .failure(.notConnectedToInternet)])

        let first = await vm.submitIdea(title: "Dark mode", description: "At night", email: nil)
        let second = await vm.submitIdea(title: " Dark mode ", description: "At night\n", email: nil)

        XCTAssertNil(first)
        XCTAssertNil(second)
        XCTAssertNil(vm.errorMessage, "nil with no errorMessage: saved, sent later")
        let waiting = unsent.ideas.filter { $0.key != "OTHER" }
        XCTAssertEqual(waiting.count, 1, "one idea waits")
        let key = try XCTUnwrap(waiting.first?.key)
        XCTAssertEqual(
            requests("POST", "/api/widget/ideas").map { $0.value(forHTTPHeaderField: "Idempotency-Key") }, [key, key],
            "one key"
        )
        XCTAssertEqual(unsent.ideas.first?.key, "OTHER", "another board's idea is left alone")

        state.reset()
        state.enqueue(.failure(.timedOut))
        await vm.submitIdea(title: "Dark mode", description: "Always", email: nil)
        let otherKey = try XCTUnwrap(requests("POST", "/api/widget/ideas").first?.value(forHTTPHeaderField: "Idempotency-Key"))
        XCTAssertNotEqual(otherKey, key, "another description is another idea")

        state.reset()
        state.enqueue(createdIdea("idea-1", status: 200))
        let third = await vm.submitIdea(title: "Dark mode", description: "At night", email: nil)

        XCTAssertEqual(third?.id, "idea-1")
        XCTAssertEqual(requests("POST", "/api/widget/ideas").first?.value(forHTTPHeaderField: "Idempotency-Key"), key)
        XCTAssertEqual(unsent.ideas.map(\.key), ["OTHER", otherKey], "it waits no more")
        XCTAssertEqual(records.sent.ideas.map(\.id), ["idea-1"])
        XCTAssertEqual(events.all, [.ideaSubmitted(ideaID: "idea-1")])
    }

    /// A 409 on an idea is the server still writing an earlier request with
    /// its key, which may yet store it: from the form as from a re-send, the
    /// idea waits with its key, never refused, and the re-send stops there.
    /// The next one gets the server's 200 with that idea, recorded once.
    @MainActor
    func testA409OnAnIdeaKeepsItWaitingWithItsKey() async {
        let clock = Clock()
        let unsent = UnsentWritesStore(defaults: nil, now: { clock.now })
        let records = makeRecords()
        let vm = makeVM(unsent: unsent, records: records)
        let inProgress = MockResponse.json(
            statusCode: 409, string: #"{ "error": "A request with this Idempotency-Key is in progress" }"#
        )
        state.enqueue(inProgress)

        let outcome = await vm.submitIdea(
            title: "Dark mode", description: nil, email: nil, acceptingRulesVersion: 1, idempotencyKey: "KEY-1"
        )

        XCTAssertEqual(outcome, .savedToSend, "the form's send")
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.pendingNotice, FZStrings.string("feedzzie.ideas.unsent"))
        XCTAssertEqual(unsent.ideas.map(\.key), ["KEY-1"])
        XCTAssertEqual(unsent.ideas.first?.state, .pending)
        XCTAssertEqual(records.moderation.acceptedRulesVersion, 1)

        clock.now += 60
        unsent.saveVote(ideaID: "x", voted: true)
        state.reset()
        state.enqueue(inProgress)
        await unsent.resend(using: makeClient(), anonymousID: "anon-1", records: records)

        XCTAssertEqual(unsent.ideas.first?.state, .pending, "a re-send's 409 is not a refusal")
        XCTAssertNotNil(unsent.vote(for: "x"), "the re-send stops at it")
        XCTAssertEqual(state.requestCount, 1)

        state.reset()
        state.enqueueAll([createdIdea("idea-1", status: 200), voteSaved])
        await unsent.resend(using: makeClient(), anonymousID: "anon-1", records: records)

        XCTAssertEqual(requests("POST", "/api/widget/ideas").first?.value(forHTTPHeaderField: "Idempotency-Key"), "KEY-1")
        XCTAssertEqual(records.sent.ideas.map(\.id), ["idea-1"])
        XCTAssertFalse(unsent.hasWritesToSend())
    }

    /// Any answer of the server is handled as before: the alert, and nothing
    /// kept.
    @MainActor
    func testAnIdeaTheServerAnsweredIsNotKept() async {
        let unsent = UnsentWritesStore(defaults: nil)
        let vm = makeVM(unsent: unsent)
        state.enqueue(.json(statusCode: 400, string: #"{ "error": "Title is too long" }"#))

        let outcome = await vm.submitIdea(title: "A", description: nil, email: nil, acceptingRulesVersion: 1, idempotencyKey: "K")

        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(vm.errorMessage, "Title is too long")
        XCTAssertTrue(unsent.ideas.isEmpty)

        // While the same idea with no answer is kept.
        state.enqueue(.failure(.timedOut))
        let kept = await vm.submitIdea(title: "A", description: nil, email: nil, acceptingRulesVersion: 1, idempotencyKey: "K")
        XCTAssertEqual(kept, .savedToSend)
        XCTAssertEqual(unsent.ideas.map(\.key), ["K"], "no answer is kept")
    }

    // MARK: - An idea sent again

    /// A server that honours `Idempotency-Key`: the idea whose answer was
    /// lost was created; sent again with the same key, the server creates
    /// nothing and answers the same idea, which the board records and shows
    /// once.
    @MainActor
    func testAnIdeaSentAgainIsStoredOnceByAServerThatHonoursTheKey() async {
        let server = FakeIdeasServer(honoursKey: true)
        state.respond(with: server.answer)
        let unsent = UnsentWritesStore(defaults: nil)
        let records = makeRecords()
        let vm = makeVM(unsent: unsent, records: records)
        let events = recordEvents()

        server.losesNextAnswer = true
        let outcome = await vm.submitIdea(title: "Dark mode", description: nil, email: nil, acceptingRulesVersion: nil, idempotencyKey: "KEY-1")
        XCTAssertEqual(outcome, .savedToSend)

        state.enqueue(page([:]))
        await vm.loadInitial()

        let keys = requests("POST", "/api/widget/ideas").map { $0.value(forHTTPHeaderField: "Idempotency-Key") }
        XCTAssertEqual(keys, ["KEY-1", "KEY-1"], "the same key on the re-send")
        XCTAssertEqual(server.created, ["idea-1"], "stored once")
        XCTAssertEqual(vm.ideas.map(\.id), ["idea-1"], "on the board once")
        XCTAssertEqual(records.sent.ideas.map(\.id), ["idea-1"], "in My ideas once")
        XCTAssertTrue(records.moderation.ownIdeaIDs.contains("idea-1"))
        XCTAssertTrue(unsent.ideas.isEmpty)
        XCTAssertEqual(events.all, [.ideaSubmitted(ideaID: "idea-1")])
    }

    /// A server that ignores the key (a self-hosted one not yet updated)
    /// stores an idea whose answer was lost twice: the SDK still sent the
    /// same key both times, which is all it can do.
    @MainActor
    func testAServerThatIgnoresTheKeyGetsTheSameKeyTwice() async {
        let server = FakeIdeasServer(honoursKey: false)
        state.respond(with: server.answer)
        let unsent = UnsentWritesStore(defaults: nil)
        let vm = makeVM(unsent: unsent)

        server.losesNextAnswer = true
        await vm.submitIdea(title: "Dark mode", description: nil, email: nil, acceptingRulesVersion: nil, idempotencyKey: "KEY-1")
        state.enqueue(page([:]))
        await vm.loadInitial()

        let keys = requests("POST", "/api/widget/ideas").map { $0.value(forHTTPHeaderField: "Idempotency-Key") }
        XCTAssertEqual(keys, ["KEY-1", "KEY-1"])
        XCTAssertEqual(server.created, ["idea-1", "idea-2"], "the limit the README states for a server that ignores it")
        XCTAssertTrue(unsent.ideas.isEmpty)
    }

    /// An idea awaiting review when it is sent again shows "In review", as
    /// one sent at once does.
    @MainActor
    func testAnIdeaSentAgainThatAwaitsReviewShowsInReview() async {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveIdea(key: "K", title: "Dark mode", description: nil, email: nil)
        let records = makeRecords()
        let vm = makeVM(unsent: unsent, records: records)
        state.enqueue(page([:]))
        state.enqueue(createdIdea("new-1", pending: true))

        await vm.loadInitial()

        XCTAssertEqual(vm.pendingIdeas.map(\.id), ["new-1"])
        XCTAssertTrue(vm.ideas.isEmpty)
        XCTAssertEqual(records.sent.ideas.first?.review, .inReview)
    }

    /// Any answer other than a success, no answer, a 429 or a 409 marks the
    /// idea refused: "My ideas" says so, and it is never sent again. A 410
    /// (the idea with that key was deleted, rejected or made private) and a
    /// 422 (that key with another idea) are.
    @MainActor
    func testAnIdeaRefusedWhenSentAgainIsMarkedAndNotSentAgain() async {
        for status in [400, 403, 410, 422] {
            state.reset()
            let unsent = UnsentWritesStore(defaults: nil)
            unsent.saveIdea(key: "K", title: "Dark mode", description: nil, email: nil)
            state.enqueue(.json(statusCode: status, string: #"{ "error": "No" }"#))
            await unsent.resend(using: makeClient(), anonymousID: "anon-1", records: makeRecords())
            XCTAssertEqual(unsent.ideas.first?.state, .rejected, "\(status)")

            await unsent.resend(using: makeClient(), anonymousID: "anon-1", records: makeRecords())
            XCTAssertEqual(requests("POST", "/api/widget/ideas").count, 1, "\(status): not sent again")
        }
    }

    /// A 2xx whose body does not read: the server took the idea, so it is
    /// not "Not sent", and it waits no more.
    @MainActor
    func testAnIdeaTheServerTookWithAnUnreadableAnswerIsNotRefused() async {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveIdea(key: "K", title: "Dark mode", description: nil, email: nil)
        XCTAssertEqual(unsent.ideas.map(\.key), ["K"], "it waits")
        state.enqueue(.json(statusCode: 201, string: "not json"))

        await unsent.resend(using: makeClient(), anonymousID: "anon-1", records: makeRecords())

        XCTAssertEqual(requests("POST", "/api/widget/ideas").count, 1, "sent again")
        XCTAssertTrue(unsent.ideas.isEmpty)
    }

    /// An idea goes only to the board it was sent to: another key or server
    /// does not get it.
    @MainActor
    func testAnIdeaIsSentAgainOnlyToItsBoard() async {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveIdea(key: "K", title: "Dark mode", description: nil, email: nil, fingerprint: "another board")

        await unsent.resend(using: makeClient(), anonymousID: "anon-1", records: makeRecords())
        XCTAssertEqual(state.requestCount, 0)
        XCTAssertEqual(unsent.ideas.first?.state, .pending)

        let vm = makeVM(unsent: unsent)
        state.enqueue(.failure(.timedOut))
        await vm.submitIdea(title: "Mine", description: nil, email: nil, acceptingRulesVersion: nil, idempotencyKey: "M")
        XCTAssertEqual(unsent.ideas.last?.fingerprint, makeClient().boardFingerprint, "kept with its board")
    }

    /// No answer, or a 429, keeps the idea waiting and stops the re-send:
    /// what comes after it is not sent.
    @MainActor
    func testNoAnswerOrA429StopsTheResendAndKeepsEverything() async {
        for answer in [MockResponse.failure(.timedOut), .json(statusCode: 502, string: "{}"), MockResponse(statusCode: 429)] {
            state.reset()
            let clock = Clock()
            let unsent = UnsentWritesStore(defaults: nil, now: { clock.now })
            unsent.saveIdea(key: "K", title: "Dark mode", description: nil, email: nil)
            clock.now += 60
            unsent.saveVote(ideaID: "x", voted: true)
            state.enqueue(answer)

            await unsent.resend(using: makeClient(), anonymousID: "anon-1", records: makeRecords())

            XCTAssertEqual(unsent.ideas.first?.state, .pending)
            XCTAssertNotNil(unsent.vote(for: "x"))
            XCTAssertEqual(state.requestCount, 1, "stopped at the first")
        }
    }

    // MARK: - Order, moments, one at a time

    /// Writes go oldest first, votes and ideas alike.
    @MainActor
    func testWritesAreSentOldestFirst() async {
        let clock = Clock()
        let unsent = UnsentWritesStore(defaults: nil, now: { clock.now })
        unsent.saveVote(ideaID: "x", voted: true)
        clock.now += 60
        unsent.saveIdea(key: "K", title: "Dark mode", description: nil, email: nil)
        clock.now += 60
        unsent.saveVote(ideaID: "y", voted: true)
        state.enqueueAll([voteSaved, createdIdea("new-1"), voteSaved])

        await unsent.resend(using: makeClient(), anonymousID: "anon-1", records: makeRecords())

        XCTAssertEqual(state.capturedRequests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }, [
            "POST /api/widget/votes", "POST /api/widget/ideas", "POST /api/widget/votes",
        ])
        XCTAssertEqual(state.capturedRequests.compactMap { body($0)["idea_id"] as? String }, ["x", "y"])
        XCTAssertFalse(unsent.hasWritesToSend())
    }

    /// An app that empties the SDK's suite while a re-send waits on the
    /// network (Hazlo's "Erase all data", key by key): an idea erased before
    /// its turn is not sent, and one already on its way is not recorded
    /// again on this device. The suite stays as the erase left it: empty.
    @MainActor
    func testAnIdeaErasedWhileTheResendRunsIsNeitherSentNorRecorded() async throws {
        // The request the erase happens during: the vote before the idea,
        // or the idea itself.
        for heldPath in ["/api/widget/votes", "/api/widget/ideas"] {
            state.reset()
            let name = temporarySuiteName()
            let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
            let clock = Clock()
            let unsent = UnsentWritesStore(defaults: defaults, now: { clock.now })
            unsent.saveVote(ideaID: "x", voted: true)
            clock.now += 60
            unsent.saveIdea(key: "K", title: "Dark mode", description: nil, email: nil)
            let moderation = BoardModerationStore(defaults: defaults)
            let sent = SentIdeaStore(defaults: defaults)
            let pending = PendingIdeaStore(defaults: defaults)
            let updates = IdeaUpdateStore(defaults: defaults)
            let records = FZIdeaRecords(
                moderation: moderation, sent: sent, pending: pending,
                updates: FZIdeaUpdatesReader(store: updates, sent: sent, pending: pending, moderation: moderation)
            )
            let held = DispatchSemaphore(value: 0)
            let idea = createdIdea("new-1", pending: true)
            state.respond { request in
                guard request.httpMethod == "POST" else { return nil }
                if request.url?.path == heldPath { _ = held.wait(timeout: .now() + 5) }
                return request.url?.path == "/api/widget/ideas" ? idea : .json(statusCode: 201, string: "{}")
            }

            let run = Task { await unsent.resend(using: makeClient(), anonymousID: "anon-1", records: records) }
            await waitUntil { !self.requests("POST", heldPath).isEmpty }
            XCTAssertEqual(requests("POST", heldPath).count, 1, "\(heldPath): on its way")
            let app = try XCTUnwrap(UserDefaults(suiteName: name))
            let keys = (app.persistentDomain(forName: name) ?? [:]).keys
            XCTAssertFalse(keys.isEmpty, "\(heldPath): the suite had something to erase")
            for key in keys { app.removeObject(forKey: key) }
            held.signal()
            await run.value

            let expectedIdeaPosts = heldPath == "/api/widget/ideas" ? 1 : 0
            XCTAssertEqual(requests("POST", "/api/widget/ideas").count, expectedIdeaPosts, "\(heldPath): not sent")
            XCTAssertEqual(
                (app.persistentDomain(forName: name) ?? [:]).keys.sorted(), [], "\(heldPath): nothing erased is written back"
            )
            XCTAssertTrue(sent.ideas.isEmpty, "\(heldPath): not in My ideas")
            XCTAssertTrue(pending.active().isEmpty, "\(heldPath): not in review")
            XCTAssertTrue(moderation.ownIdeaIDs.isEmpty, "\(heldPath): not marked own")
            XCTAssertTrue(updates.followed.isEmpty, "\(heldPath): not followed")
            XCTAssertFalse(unsent.hasWritesToSend(), heldPath)
        }
    }

    /// The second moment: when `configure`'s `/config` answers, what waits
    /// is sent; when it fails, nothing is.
    @MainActor
    func testWhenConfigAnswersTheWritesWaitingAreSent() async {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveVote(ideaID: "x", voted: true)
        let resending = Feedzzie.ConfigResend(unsent: unsent, records: makeRecords(), anonymousID: { "anon-1" })

        state.enqueue(.json(statusCode: 500, string: #"{ "error": "down" }"#))
        state.enqueue(.json(statusCode: 500, string: #"{ "error": "down" }"#))
        await Feedzzie.bootstrapConfigForTesting(using: makeClient(), resending: resending).value
        XCTAssertTrue(requests("POST", "/api/widget/votes").isEmpty, "/config did not answer")
        XCTAssertNotNil(unsent.vote(for: "x"))

        state.reset()
        state.enqueue(.json(statusCode: 200, string: #"{ "settings": {} }"#))
        state.enqueue(voteSaved)
        await Feedzzie.bootstrapConfigForTesting(using: makeClient(), resending: resending).value

        XCTAssertEqual(requests("POST", "/api/widget/votes").count, 1)
        XCTAssertEqual(requests("POST", "/api/widget/votes").first.map(body)?["anonymous_id"] as? String, "anon-1")
        XCTAssertNil(unsent.vote(for: "x"))
    }

    /// The first moment: a first page that fails sends nothing; one that
    /// loads sends what waits.
    @MainActor
    func testAFailedLoadSendsNothingAndALoadThatSucceedsSends() async {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveVote(ideaID: "x", voted: true)
        let vm = makeVM(unsent: unsent)
        state.enqueue(.failure(.timedOut))
        await vm.loadInitial()
        XCTAssertTrue(requests("POST", "/api/widget/votes").isEmpty)

        state.enqueue(page(["a": 1]))
        state.enqueue(votesBatch([:]))
        state.enqueue(voteSaved)
        await vm.loadInitial()
        XCTAssertEqual(requests("POST", "/api/widget/votes").count, 1)
        XCTAssertNil(unsent.vote(for: "x"))
    }

    /// One re-send at a time: a second one asked for while the first runs
    /// waits for it and sends nothing, so a write that just got no answer is
    /// not sent again at once.
    @MainActor
    func testOneResendAtATime() async {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveVote(ideaID: "x", voted: true)
        state.respond { request in
            guard request.url?.path == "/api/widget/votes" else { return nil }
            Thread.sleep(forTimeInterval: 0.3)
            return .failure(.timedOut)
        }
        let client = makeClient()
        let records = makeRecords()

        async let first: Void = unsent.resend(using: client, anonymousID: "anon-1", records: records)
        async let second: Void = unsent.resend(using: client, anonymousID: "anon-1", records: records)
        _ = await (first, second)

        XCTAssertEqual(requests("POST", "/api/widget/votes").count, 1)
        XCTAssertNotNil(unsent.vote(for: "x"), "kept for the next moment")
        XCTAssertFalse(unsent.isResending)
    }

    // MARK: - Limits

    /// 100 votes, 10 ideas (a refused one goes first), 30 days.
    @MainActor
    func testTheLimits() {
        let clock = Clock()
        let unsent = UnsentWritesStore(defaults: nil, now: { clock.now })
        for index in 0..<105 {
            unsent.saveVote(ideaID: "v\(index)", voted: true)
        }
        XCTAssertEqual(unsent.votes.count, 100)
        XCTAssertNil(unsent.vote(for: "v4"), "the oldest go")
        XCTAssertNotNil(unsent.vote(for: "v104"))

        unsent.saveIdea(key: "refused", title: "R", description: nil, email: nil)
        unsent.markRejected(key: "refused")
        for index in 0..<10 {
            unsent.saveIdea(key: "k\(index)", title: "T", description: nil, email: nil)
        }
        XCTAssertEqual(unsent.ideas.map(\.key), (0..<10).map { "k\($0)" }, "the refused one went first")
        unsent.saveIdea(key: "k10", title: "T", description: nil, email: nil)
        XCTAssertEqual(unsent.ideas.first?.key, "k1", "then the oldest")

        clock.now += UnsentWritesStore.lifetime
        XCTAssertNil(unsent.vote(for: "v104"))
        XCTAssertTrue(unsent.ideasNewestFirst.isEmpty)
        XCTAssertFalse(unsent.hasWritesToSend())
    }

    /// Kept in the SDK's suite under its own keys, read back by the next
    /// launch; a state this version does not know is never sent.
    @MainActor
    func testWritesSurviveALaunch() throws {
        let suite = try XCTUnwrap(UserDefaults(suiteName: temporarySuiteName()))
        let unsent = UnsentWritesStore(defaults: suite)
        unsent.saveVote(ideaID: "x", voted: false)
        unsent.saveIdea(key: "K", title: "Dark mode", description: "At night", email: nil)
        XCTAssertNotNil(suite.data(forKey: "com.feedzzie.sdk.unsentVotes"))
        XCTAssertNotNil(suite.data(forKey: "com.feedzzie.sdk.unsentIdeas"))

        let next = UnsentWritesStore(defaults: suite)
        XCTAssertEqual(next.vote(for: "x")?.voted, false)
        XCTAssertEqual(next.ideas.first?.description, "At night")

        let future = #"[{ "key": "F", "title": "T", "savedAt": \#(Date().timeIntervalSinceReferenceDate), "state": "held" }]"#
        suite.set(Data(future.utf8), forKey: "com.feedzzie.sdk.unsentIdeas")
        XCTAssertEqual(UnsentWritesStore(defaults: suite).ideas.first?.state, .rejected)
    }

    // MARK: - My ideas

    /// An idea sent again while "My ideas" is open leaves its waiting row
    /// and shows among the ideas sent, at once: it never disappears.
    @MainActor
    func testAnIdeaSentWhileMyIdeasIsOpenMovesToTheIdeasSent() async {
        let unsent = UnsentWritesStore(defaults: nil)
        unsent.saveIdea(key: "K", title: "Dark mode", description: nil, email: nil)
        let records = makeRecords()
        let vm = MyIdeasVM(client: makeClient(), store: records.sent, unsent: unsent)
        XCTAssertEqual(vm.unsentIdeas.map(\.key), ["K"])
        state.enqueue(createdIdea("new-1"))

        await unsent.resend(using: makeClient(), anonymousID: "anon-1", records: records)

        XCTAssertTrue(vm.unsentIdeas.isEmpty)
        XCTAssertEqual(vm.ideas.map(\.id), ["new-1"])
    }

    /// "My ideas" shows the ideas waiting on top, newest first: "Saved
    /// today" and "Waiting to send", or "The board didn't accept it" and
    /// "Not sent". It asks the server nothing about them.
    @MainActor
    func testMyIdeasShowsTheIdeasWaitingAndRefused() async {
        let clock = Clock()
        let unsent = UnsentWritesStore(defaults: nil, now: { clock.now })
        unsent.saveIdea(key: "old", title: "Refused one", description: nil, email: nil)
        unsent.markRejected(key: "old")
        clock.now += 60
        unsent.saveIdea(key: "new", title: "Waiting one", description: nil, email: nil)
        let vm = MyIdeasVM(client: makeClient(), store: SentIdeaStore(defaults: nil), unsent: unsent)

        await vm.load()

        XCTAssertEqual(vm.unsentIdeas.map(\.title), ["Waiting one", "Refused one"])
        XCTAssertFalse(vm.showsEmptyState)
        XCTAssertFalse(vm.showsSpinner)
        XCTAssertEqual(state.requestCount, 0)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let waiting = FZMyIdeaLabel.label(forUnsent: vm.unsentIdeas[0], now: clock.now, calendar: calendar)
        XCTAssertEqual(waiting, FZMyIdeaLabel(detail: FZStrings.string("feedzzie.myIdeas.saved.today"), badge: .unsent))
        let yesterday = FZMyIdeaLabel.label(forUnsent: vm.unsentIdeas[0], now: clock.now + 86_400, calendar: calendar)
        XCTAssertEqual(yesterday.detail, FZStrings.string("feedzzie.myIdeas.saved.yesterday"))
        let later = FZMyIdeaLabel.label(
            forUnsent: vm.unsentIdeas[0], now: clock.now + 9 * 86_400, calendar: calendar, locale: Locale(identifier: "en_US")
        )
        XCTAssertEqual(later.detail, FZStrings.format("feedzzie.myIdeas.saved.date", "Nov 6"), "kept on Nov 6, 2026 (UTC)")
        let refused = FZMyIdeaLabel.label(forUnsent: vm.unsentIdeas[1], now: clock.now, calendar: calendar)
        XCTAssertEqual(refused, FZMyIdeaLabel(detail: FZStrings.string("feedzzie.myIdeas.notSent.reason"), badge: .notSent))

        unsent.markRejected(key: "new")
        XCTAssertEqual(vm.unsentIdeas.first?.state, .rejected, "a re-send that ends while the screen is open shows at once")
    }
}

/// The ideas route of a server, with state: `POST /api/widget/ideas` creates
/// an idea, and with `honoursKey` a request whose `Idempotency-Key` it has
/// seen creates nothing and answers 200 with the same idea. Other requests
/// take the queue.
private final class FakeIdeasServer: @unchecked Sendable {
    private let lock = NSLock()
    private let honoursKey: Bool
    private var byKey: [String: String] = [:]
    private var _created: [String] = []
    private var _losesNextAnswer = false

    init(honoursKey: Bool) {
        self.honoursKey = honoursKey
    }

    /// The ideas it created, in order.
    var created: [String] { lock.withLock { _created } }

    /// The next idea is created but its answer is lost: the connection times
    /// out after the server saved it.
    var losesNextAnswer: Bool {
        get { lock.withLock { _losesNextAnswer } }
        set { lock.withLock { _losesNextAnswer = newValue } }
    }

    func answer(_ request: URLRequest) -> MockResponse? {
        guard request.httpMethod == "POST", request.url?.path == "/api/widget/ideas" else { return nil }
        return lock.withLock {
            let key = request.value(forHTTPHeaderField: "Idempotency-Key")
            if honoursKey, let key, let id = byKey[key] {
                return Self.idea(id, status: 200)
            }
            let id = "idea-\(_created.count + 1)"
            _created.append(id)
            if let key { byKey[key] = id }
            if _losesNextAnswer {
                _losesNextAnswer = false
                return .failure(.timedOut)
            }
            return Self.idea(id, status: 201)
        }
    }

    private static func idea(_ id: String, status: Int) -> MockResponse {
        .json(statusCode: status, string: #"""
        { "idea": { "id": "\#(id)", "title": "Dark mode", "description": null, "status": "open",
          "vote_count": 0, "comment_count": 0, "created_at": "2026-11-10T10:00:00.000Z", "topic": null },
          "pending": false }
        """#)
    }
}
