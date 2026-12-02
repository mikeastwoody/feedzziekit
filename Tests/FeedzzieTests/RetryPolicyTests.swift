import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.2.2, the retry contract:
/// a call is sent again once at most, whatever the cause, from one budget
/// shared by a 429, a 5xx and a lost connection. A 429 is waited only when it
/// asks for 10 s or less; a 5xx and a lost connection send only a read again,
/// with jitter; a timeout never; a write never after a 5xx. In 0.2.1 a call
/// could be four requests (three retries of any 429 or 5xx, writes included,
/// with no jitter), and the first 0.2.2 draft five.
///
/// Each test counts the requests on a `URLProtocol` and records the client's
/// waits instead of waiting them.
final class RetryPolicyTests: XCTestCase {

    private var state: MockURLProtocolState!
    private var waits: WaitLog!

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
        waits = WaitLog()
    }

    override func tearDown() {
        state.unregister()
        state = nil
        waits = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// The waits a client asked for before sending a call again.
    final class WaitLog: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [TimeInterval] = []

        var delays: [TimeInterval] { lock.withLock { recorded } }

        func record(_ delay: TimeInterval) {
            lock.withLock { recorded.append(delay) }
        }
    }

    /// A client with the default budget unless told otherwise, whose waits are
    /// recorded, not waited.
    private func makeClient(maxRetries: Int = 1) -> FeedzzieAPIClient {
        let waits = self.waits!
        return FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            bundleId: nil,
            session: URLSession(configuration: state.makeConfiguration()),
            maxRetries: maxRetries,
            pause: { waits.record($0) }
        )
    }

    private func status(_ code: Int, retryAfter: String? = nil) -> MockResponse {
        var headers = ["Content-Type": "application/json"]
        if let retryAfter { headers["Retry-After"] = retryAfter }
        return MockResponse(statusCode: code, headers: headers, body: Data(#"{ "error": "Nope" }"#.utf8))
    }

    private let emptyPage = MockResponse.json(statusCode: 200, string: #"{ "ideas": [], "total": 0, "hasMore": false }"#)

    private let castVote = MockResponse.json(statusCode: 201, string: #"""
    { "vote": { "id": "v1", "idea_id": "a", "anonymous_id": "anon-1", "created_at": "2026-10-20T10:00:00.000Z" } }
    """#)

    /// Runs `call`, which must fail, and returns its ``FeedzzieError``.
    private func failure(
        of call: () async throws -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async -> FeedzzieError? {
        do {
            try await call()
            XCTFail("the call succeeded", file: file, line: line)
            return nil
        } catch let error as FeedzzieError {
            return error
        } catch {
            XCTFail("not a FeedzzieError: \(error)", file: file, line: line)
            return nil
        }
    }

    // MARK: - 5xx

    /// `POST /ideas` answered 500: one request and the server error. The
    /// server may have saved the idea; a second request would duplicate it.
    func testAnIdeaAnswered500IsNotSentAgain() async {
        let client = makeClient()
        state.enqueue(status(500))
        state.enqueue(.json(statusCode: 201, string: "{}"))

        let error = await failure { _ = try await client.postIdea(title: "Widgets", anonymousId: "anon-1") }

        XCTAssertEqual(error, .server(statusCode: 500, message: "Nope"))
        XCTAssertEqual(state.requestCount, 1)
        XCTAssertTrue(waits.delays.isEmpty)
    }

    /// No write is sent again after a 5xx: a vote, a vote removed, a comment,
    /// the user's profile.
    func testNoWriteIsSentAgainAfterA5xx() async {
        let client = makeClient(maxRetries: 3)
        let writes: [(String, () async throws -> Void)] = [
            ("vote", { _ = try await client.vote(ideaId: "a", anonymousId: "anon-1") }),
            ("unvote", { try await client.unvote(ideaId: "a", anonymousId: "anon-1") }),
            ("comment", { _ = try await client.postComment(ideaId: "a", content: "Yes", anonymousId: "anon-1") }),
            ("identify", { _ = try await client.identify(anonymousId: "anon-1", email: "a@b.c") }),
        ]
        for (name, write) in writes {
            state.reset()
            state.enqueue(status(503))
            state.enqueue(castVote)
            _ = await failure(of: write)
            XCTAssertEqual(state.requestCount, 1, name)
        }
        XCTAssertTrue(waits.delays.isEmpty)
    }

    /// `GET /ideas` answered 500, then 200: two requests, after a wait of
    /// 0.5 to 1.5 s.
    func testAReadAnswered500IsSentAgainOnceAfterAJitteredWait() async throws {
        let client = makeClient()
        state.enqueue(status(500))
        state.enqueue(emptyPage)

        _ = try await client.ideas()

        XCTAssertEqual(state.requestCount, 2)
        XCTAssertEqual(waits.delays.count, 1)
        let wait = try XCTUnwrap(waits.delays.first)
        XCTAssertTrue((0.5...1.5).contains(wait), "\(wait)")
    }

    /// `GET /ideas` answered 500 twice: two requests and the error, never a
    /// third, whatever the budget.
    func testAReadAnswered500TwiceFailsAfterTwoRequests() async {
        for maxRetries in [1, 3] {
            state.reset()
            let client = makeClient(maxRetries: maxRetries)
            state.enqueueAll([status(500), status(500), emptyPage])

            let error = await failure { _ = try await client.ideas() }

            XCTAssertEqual(error, .server(statusCode: 500, message: "Nope"), "budget \(maxRetries)")
            XCTAssertEqual(state.requestCount, 2, "budget \(maxRetries)")
        }
    }

    /// A 503 asking for more than 10 s is not waited, even for a read.
    func testA503WithALongRetryAfterIsNotSentAgain() async {
        let client = makeClient()
        state.enqueue(status(503, retryAfter: "30"))
        state.enqueue(emptyPage)

        _ = await failure { _ = try await client.ideas() }

        XCTAssertEqual(state.requestCount, 1)
    }

    // MARK: - 429

    /// A 429 with `Retry-After: 5` on `POST /votes` sends the vote again once
    /// (the server did not process it), after 5 s plus 0–1 s of jitter.
    func testA429WithAShortRetryAfterSendsAVoteAgain() async throws {
        let client = makeClient()
        state.enqueue(status(429, retryAfter: "5"))
        state.enqueue(castVote)

        _ = try await client.vote(ideaId: "a", anonymousId: "anon-1")

        XCTAssertEqual(state.requestCount, 2)
        let wait = try XCTUnwrap(waits.delays.first)
        XCTAssertTrue((5...6).contains(wait), "\(wait)")
    }

    /// A 429 with `Retry-After: 30`: one request and `rateLimited(30)`.
    func testA429WithALongRetryAfterEndsTheCall() async {
        let client = makeClient()
        state.enqueue(status(429, retryAfter: "30"))
        state.enqueue(castVote)

        let error = await failure { _ = try await client.vote(ideaId: "a", anonymousId: "anon-1") }

        XCTAssertEqual(error, .rateLimited(retryAfter: 30))
        XCTAssertEqual(state.requestCount, 1)
    }

    /// A 429 that does not say how long to wait: one request.
    func testA429WithoutRetryAfterEndsTheCall() async {
        let client = makeClient()
        state.enqueue(status(429))
        state.enqueue(castVote)

        let error = await failure { _ = try await client.vote(ideaId: "a", anonymousId: "anon-1") }

        XCTAssertEqual(error, .rateLimited(retryAfter: nil))
        XCTAssertEqual(state.requestCount, 1)
    }

    /// A 429 then a 500 on a read: the budget is spent, two requests.
    func testA429ThenA500IsTwoRequests() async {
        let client = makeClient()
        state.enqueueAll([status(429, retryAfter: "1"), status(500), emptyPage])

        _ = await failure { _ = try await client.ideas() }

        XCTAssertEqual(state.requestCount, 2)
    }

    // MARK: - A lost connection

    /// The connection lost (-1005) on a read, then a 500: two requests in
    /// all, the second after 0.5–1.5 s.
    func testALostConnectionThenA500IsTwoRequests() async throws {
        let client = makeClient()
        state.enqueueAll([.failure(.networkConnectionLost), status(500), emptyPage])

        let error = await failure { _ = try await client.ideas() }

        XCTAssertEqual(error, .server(statusCode: 500, message: "Nope"))
        XCTAssertEqual(state.requestCount, 2)
        let wait = try XCTUnwrap(waits.delays.first)
        XCTAssertTrue((0.5...1.5).contains(wait), "\(wait)")
    }

    /// A read that timed out is not sent again: the server is already slow.
    func testATimedOutReadIsNotSentAgain() async {
        let client = makeClient()
        state.enqueue(.failure(.timedOut))
        state.enqueue(emptyPage)

        let error = await failure { _ = try await client.ideas() }

        guard case .network = error else { return XCTFail("\(String(describing: error))") }
        XCTAssertEqual(state.requestCount, 1)
    }

    /// With no budget (`maxRetries: 0`) nothing is sent again.
    func testNoBudgetSendsEveryCallOnce() async {
        let client = makeClient(maxRetries: 0)
        state.enqueueAll([.failure(.networkConnectionLost), emptyPage])

        _ = await failure { _ = try await client.ideas() }

        XCTAssertEqual(state.requestCount, 1)
    }

    // MARK: - Retry-After

    /// `Retry-After` is read in seconds or as an HTTP date (the seconds until
    /// then, 0 once past); anything else is no `Retry-After`.
    func testRetryAfterIsReadInSecondsOrAsAnHTTPDate() {
        let now = Date(timeIntervalSince1970: 1_793_181_600) // Wed, 28 Oct 2026 10:00:00 GMT
        XCTAssertEqual(FeedzzieAPIClient.retryAfterSeconds("7", now: now), 7)
        XCTAssertEqual(FeedzzieAPIClient.retryAfterSeconds(" 30 ", now: now), 30)
        XCTAssertEqual(FeedzzieAPIClient.retryAfterSeconds("Wed, 28 Oct 2026 10:00:05 GMT", now: now), 5)
        XCTAssertEqual(FeedzzieAPIClient.retryAfterSeconds("Wed, 28 Oct 2026 09:59:00 GMT", now: now), 0)
        XCTAssertNil(FeedzzieAPIClient.retryAfterSeconds("soon", now: now))
    }

    /// A 429 whose `Retry-After` is an HTTP date a few seconds ahead is
    /// waited, as one in seconds would be.
    func testA429WithAnHTTPDateIsWaited() async throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        let client = makeClient()
        state.enqueue(status(429, retryAfter: formatter.string(from: Date().addingTimeInterval(5))))
        state.enqueue(castVote)

        _ = try await client.vote(ideaId: "a", anonymousId: "anon-1")

        XCTAssertEqual(state.requestCount, 2)
        let wait = try XCTUnwrap(waits.delays.first)
        XCTAssertTrue((3...6).contains(wait), "\(wait)")
    }

    /// No wait is ever longer than the 60 s cap or than 10 s plus jitter.
    func testNoWaitPassesTheCap() {
        for _ in 0..<200 {
            for retryAfter in [nil, 0, 4.5, 10] as [TimeInterval?] {
                for status in [429, 500, 503] {
                    guard let retry = FeedzzieAPIClient.retry(afterStatus: status, retryAfter: retryAfter, isRead: true) else { continue }
                    XCTAssertLessThanOrEqual(retry.delay, min(FeedzzieAPIClient.maxBackoff, 11))
                }
            }
        }
        XCTAssertNil(FeedzzieAPIClient.retry(afterStatus: 429, retryAfter: 10.5, isRead: true))
        XCTAssertNil(FeedzzieAPIClient.retry(afterStatus: 404, retryAfter: 1, isRead: true))
        XCTAssertNil(FeedzzieAPIClient.retry(afterStatus: 500, retryAfter: nil, isRead: false))
        XCTAssertNotNil(FeedzzieAPIClient.retry(afterStatus: 429, retryAfter: 1, isRead: false), "a 429 was not processed")
    }
}
