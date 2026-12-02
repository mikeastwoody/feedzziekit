import XCTest
@testable import Feedzzie

/// The fallback host: when the SDK cannot connect to its host (Spanish ISPs
/// block feedzzie.com's addresses during LaLiga matches), it sends the call to
/// a second hostname of the same service and stays there; a read tests the
/// primary again every 10 minutes.
final class FallbackHostTests: XCTestCase {

    private var state: MockURLProtocolState!
    private var session: URLSession!
    private var clock: TestClock!
    private var failover: HostFailover!

    private let primary = URL(string: "https://primary.test")!
    private let fallback = URL(string: "https://fallback.test")!

    private let ideasJSON = """
    { "ideas": [{ "id": "idea-1", "title": "Dark mode", "description": null, "status": "open",
      "vote_count": 5, "comment_count": 0, "created_at": "2026-06-17T10:00:00.000Z", "topic": null }],
      "total": 1, "hasMore": false }
    """

    private let voteJSON = #"{ "vote": { "id": "v1", "idea_id": "idea-1", "anonymous_id": "anon-1" } }"#

    private let createdIdeaJSON = """
    { "idea": { "id": "new-idea", "title": "My new idea", "description": null, "status": "open",
      "vote_count": 0, "comment_count": 0, "created_at": "2026-06-17T12:00:00.000Z", "topic": null } }
    """

    /// Every failure that moves a read to the fallback.
    private let triggers: [URLError.Code] = [
        .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed,
    ]

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
        session = URLSession(configuration: state.makeConfiguration())
        let clock = TestClock()
        self.clock = clock
        failover = HostFailover(now: { clock.now })
        MainActor.assumeIsolated { Feedzzie.reset() }
    }

    override func tearDown() {
        session.invalidateAndCancel()
        session = nil
        state.unregister()
        state = nil
        failover = nil
        clock = nil
        super.tearDown()
    }

    /// A state of its own, on the test's clock.
    private func freshFailover() -> HostFailover {
        let clock: TestClock = self.clock
        return HostFailover(now: { clock.now })
    }

    private func makeClient(fallbackURL: URL?, timeout: TimeInterval = 30) -> FeedzzieAPIClient {
        FeedzzieAPIClient(
            baseURL: primary,
            apiKey: "fz_pub_test",
            bundleId: nil,
            session: session,
            timeout: timeout,
            maxRetries: 1,
            fallbackURL: fallbackURL,
            failover: failover,
            pause: { _ in }
        )
    }

    private func makeClient() -> FeedzzieAPIClient {
        makeClient(fallbackURL: fallback)
    }

    /// The host of each request sent, in order.
    private var hosts: [String] {
        state.capturedRequests.map { $0.url?.host ?? "?" }
    }

    /// The timeout of each request sent, in order.
    private var timeouts: [TimeInterval] {
        state.capturedRequests.map(\.timeoutInterval)
    }

    /// What a read sees of `primary` with `fallback` in the test's state.
    private var primaryState: HostFailover.State {
        failover.state(of: primary, fallback: fallback, isRead: true)
    }

    // MARK: - What moves a call

    func testEachConnectionFailureMovesAReadToTheFallback() async throws {
        for code in triggers {
            state.reset()
            failover = freshFailover()
            state.enqueue(.failure(code))
            state.enqueue(.json(statusCode: 200, string: ideasJSON))

            let response = try await makeClient().ideas()

            XCTAssertEqual(response.ideas.map(\.id), ["idea-1"], "\(code)")
            XCTAssertEqual(hosts, ["primary.test", "fallback.test"], "\(code)")
            XCTAssertEqual(primaryState, .failedOver, "\(code)")
        }
    }

    func testAnHTTPAnswerNeverMovesTheCall() async {
        // 500 is a read's one retry, to the same host; 403 and 429 (no
        // Retry-After) are not sent again.
        let cases: [(status: Int, sends: Int)] = [(500, 2), (403, 1), (429, 1)]
        for (status, sends) in cases {
            state.reset()
            failover = freshFailover()
            state.enqueueAll(Array(repeating: .json(statusCode: status, string: #"{ "error": "x" }"#), count: 2))
            state.enqueue(.json(statusCode: 200, string: ideasJSON))

            do {
                _ = try await makeClient().ideas()
                XCTFail("\(status) should throw")
            } catch {}

            XCTAssertEqual(hosts, Array(repeating: "primary.test", count: sends), "\(status)")
            XCTAssertEqual(primaryState, .answered, "\(status)")
        }
    }

    func testNoNetworkDoesNotMoveTheCall() async {
        state.enqueue(.failure(.notConnectedToInternet))
        state.enqueue(.failure(.notConnectedToInternet))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))

        do {
            _ = try await makeClient().ideas()
            XCTFail("should throw")
        } catch {}

        XCTAssertEqual(hosts, ["primary.test", "primary.test"])
        XCTAssertEqual(primaryState, .unknown)
    }

    /// A lost connection was a connection: the read goes to the primary again,
    /// as before the fallback existed.
    func testALostConnectionRetriesThePrimary() async throws {
        state.enqueue(.failure(.networkConnectionLost))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))

        _ = try await makeClient().ideas()

        XCTAssertEqual(hosts, ["primary.test", "primary.test"])
        XCTAssertEqual(primaryState, .answered)
    }

    /// The fallback does not spend the one retry: it is another host.
    func testTheFallbackKeepsTheRetryBudget() async throws {
        state.enqueue(.failure(.timedOut))
        state.enqueue(.json(statusCode: 503, string: #"{ "error": "busy" }"#))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))

        _ = try await makeClient().ideas()

        XCTAssertEqual(hosts, ["primary.test", "fallback.test", "fallback.test"])
    }

    // MARK: - Writes

    func testAWriteAfterATimeoutIsNotSentAgain() async {
        state.enqueue(.failure(.timedOut))
        state.enqueue(.json(statusCode: 201, string: createdIdeaJSON))

        do {
            _ = try await makeClient().createIdea(title: "My new idea", anonymousId: "anon-1")
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? FeedzzieError, .network(underlying: URLError(.timedOut).localizedDescription))
        }

        XCTAssertEqual(hosts, ["primary.test"])
    }

    func testAWriteAfterAFailedTLSHandshakeIsNotSentAgain() async {
        state.enqueue(.failure(.secureConnectionFailed))
        state.enqueue(.json(statusCode: 201, string: createdIdeaJSON))

        do {
            _ = try await makeClient().createIdea(title: "My new idea", anonymousId: "anon-1")
            XCTFail("should throw")
        } catch {}

        XCTAssertEqual(hosts, ["primary.test"])
    }

    func testAWriteThatCouldNotConnectGoesToTheFallback() async throws {
        state.enqueue(.failure(.cannotConnectToHost))
        state.enqueue(.json(statusCode: 201, string: createdIdeaJSON))

        let idea = try await makeClient().createIdea(title: "My new idea", anonymousId: "anon-1")

        XCTAssertEqual(idea.id, "new-idea")
        XCTAssertEqual(hosts, ["primary.test", "fallback.test"])
        XCTAssertEqual(state.capturedRequests.map(\.httpMethod), ["POST", "POST"])
    }

    // MARK: - Stickiness

    func testTheCallsStayOnTheFallbackForTenMinutesThenTryThePrimary() async throws {
        let client = makeClient()
        state.enqueue(.failure(.timedOut))
        state.enqueueAll(Array(repeating: .json(statusCode: 200, string: ideasJSON), count: 4))

        _ = try await client.ideas()
        XCTAssertEqual(hosts, ["primary.test", "fallback.test"])

        // Another client of the same primary goes straight to the fallback.
        _ = try await makeClient().ideas()
        XCTAssertEqual(hosts.last, "fallback.test")

        clock.advance(by: HostFailover.stickiness - 1)
        _ = try await client.ideas()
        XCTAssertEqual(hosts.last, "fallback.test")

        clock.advance(by: 2)
        _ = try await client.ideas()
        XCTAssertEqual(hosts.last, "primary.test")
        XCTAssertEqual(hosts.count, 5)
        XCTAssertEqual(primaryState, .answered)
    }

    /// A fallback that stops connecting does not keep the calls: the call
    /// goes back to the primary.
    func testAFallbackThatDoesNotConnectSendsTheCallBackToThePrimary() async throws {
        failover.failedOver(primary, fallback: fallback)
        state.enqueue(.failure(.cannotConnectToHost))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))

        _ = try await makeClient().ideas()

        XCTAssertEqual(hosts, ["fallback.test", "primary.test"])
        // The primary attempt can no longer move: it keeps the call's own timeout.
        XCTAssertEqual(timeouts, [30, 30])
        XCTAssertEqual(primaryState, .answered)
    }

    /// After 10 minutes a read tests the primary; a vote or an idea does not,
    /// and stays on the fallback while the block lasts.
    func testAfterTenMinutesWritesStayOnTheFallbackUntilAReadTestsThePrimary() async throws {
        let client = makeClient()
        state.enqueue(.failure(.timedOut))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        _ = try await client.ideas()
        XCTAssertEqual(hosts, ["primary.test", "fallback.test"])

        clock.advance(by: HostFailover.stickiness + 1)
        XCTAssertEqual(primaryState, .unknown)
        XCTAssertEqual(failover.state(of: primary, fallback: fallback, isRead: false), .failedOver)

        state.reset()
        state.enqueue(.json(statusCode: 201, string: voteJSON))
        state.enqueue(.json(statusCode: 201, string: createdIdeaJSON))
        let vote = try await client.vote(ideaId: "idea-1", anonymousId: "anon-1")
        let idea = try await client.createIdea(title: "My new idea", anonymousId: "anon-1")
        XCTAssertEqual(vote.ideaId, "idea-1")
        XCTAssertEqual(idea.id, "new-idea")
        XCTAssertEqual(hosts, ["fallback.test", "fallback.test"])
        XCTAssertEqual(state.capturedRequests.map(\.httpMethod), ["POST", "POST"])

        // The next read tests the primary, still blocked: the 10 minutes
        // start again.
        state.reset()
        state.enqueue(.failure(.timedOut))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        _ = try await client.ideas()
        XCTAssertEqual(hosts, ["primary.test", "fallback.test"])
        XCTAssertEqual(timeouts.first, HostFailover.unknownPrimaryTimeout)
        XCTAssertEqual(primaryState, .failedOver)

        clock.advance(by: HostFailover.stickiness - 1)
        state.reset()
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        _ = try await client.ideas()
        XCTAssertEqual(hosts, ["fallback.test"])
    }

    /// A read that finds the primary healthy sends the writes back to it.
    func testAReadThatFindsThePrimaryHealthySendsWritesBack() async throws {
        let client = makeClient()
        failover.failedOver(primary, fallback: fallback)
        clock.advance(by: HostFailover.stickiness + 1)

        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        state.enqueue(.json(statusCode: 201, string: voteJSON))
        _ = try await client.ideas()
        _ = try await client.vote(ideaId: "idea-1", anonymousId: "anon-1")

        XCTAssertEqual(hosts, ["primary.test", "primary.test"])
        XCTAssertEqual(failover.state(of: primary, fallback: fallback, isRead: false), .answered)
    }

    // MARK: - Timeouts

    func testOnlyAReadToAnUnknownPrimaryHasTheShortTimeout() async throws {
        let client = makeClient()
        let readUnknown = await client.attemptTimeout(mayMove: true, isRead: true)
        let writeUnknown = await client.attemptTimeout(mayMove: true, isRead: false)
        let readThatCannotMove = await client.attemptTimeout(mayMove: false, isRead: true)
        XCTAssertEqual(readUnknown, HostFailover.unknownPrimaryTimeout)
        XCTAssertEqual(writeUnknown, 30)
        XCTAssertEqual(readThatCannotMove, 30)

        failover.primaryAnswered(primary, fallback: fallback)
        let readAnswered = await client.attemptTimeout(mayMove: true, isRead: true)
        XCTAssertEqual(readAnswered, 30)

        // Ten minutes later the primary is unknown again.
        clock.advance(by: HostFailover.stickiness)
        let readLater = await client.attemptTimeout(mayMove: true, isRead: true)
        XCTAssertEqual(readLater, HostFailover.unknownPrimaryTimeout)

        let noFallback = makeClient(fallbackURL: nil)
        let readNoFallback = await noFallback.attemptTimeout(mayMove: true, isRead: true)
        XCTAssertEqual(readNoFallback, 30)
    }

    // MARK: - Both hosts fail

    func testWhenBothHostsFailTheCallEndsInTodaysError() async {
        state.enqueue(.failure(.timedOut))
        let todays: FeedzzieError
        do {
            _ = try await makeClient(fallbackURL: nil).ideas()
            return XCTFail("should throw")
        } catch {
            todays = error as! FeedzzieError
        }

        state.reset()
        state.enqueue(.failure(.timedOut))
        state.enqueue(.failure(.cannotFindHost))
        state.enqueue(.failure(.cannotFindHost))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        do {
            _ = try await makeClient().ideas()
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? FeedzzieError, todays)
        }

        // The one retry goes to the fallback, never back to the primary.
        XCTAssertEqual(hosts, ["primary.test", "fallback.test", "fallback.test"])
        // Nothing keeps later calls on a fallback that does not connect.
        XCTAssertEqual(primaryState, .unknown)
    }

    /// The retry is decided by the fallback's own failure, whatever the
    /// primary's was: a fallback whose name does not resolve for a moment (a
    /// switch from Wi-Fi to cellular) is sent the read again after a primary
    /// that timed out, and answers.
    func testAFallbackThatCannotConnectForAMomentIsRetriedAfterThePrimaryTimedOut() async throws {
        state.enqueue(.failure(.timedOut))
        state.enqueue(.failure(.cannotFindHost))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))

        let response = try await makeClient().ideas()

        XCTAssertEqual(response.ideas.map(\.id), ["idea-1"])
        XCTAssertEqual(hosts, ["primary.test", "fallback.test", "fallback.test"])
        XCTAssertEqual(timeouts, [HostFailover.unknownPrimaryTimeout, 30, 30])
        XCTAssertEqual(primaryState, .failedOver)
    }

    /// The same when the primary could not connect either: the retry goes to
    /// the fallback, not back to the primary.
    func testWhenTheFallbackCannotConnectEitherTheRetryGoesToTheFallback() async throws {
        state.enqueue(.failure(.cannotFindHost))
        state.enqueue(.failure(.cannotFindHost))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))

        let response = try await makeClient().ideas()

        XCTAssertEqual(response.ideas.map(\.id), ["idea-1"])
        XCTAssertEqual(hosts, ["primary.test", "fallback.test", "fallback.test"])
        XCTAssertEqual(primaryState, .failedOver)
    }

    /// A fallback that times out is not sent the read again, whatever the
    /// primary's failure was: the call ends in the primary's error.
    func testAFallbackThatTimesOutIsNotSentAgain() async {
        state.enqueue(.failure(.cannotFindHost))
        state.enqueue(.failure(.timedOut))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))

        do {
            _ = try await makeClient().ideas()
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? FeedzzieError, .network(underlying: URLError(.cannotFindHost).localizedDescription))
        }

        XCTAssertEqual(hosts, ["primary.test", "fallback.test"])
        XCTAssertEqual(primaryState, .unknown)
    }

    /// A lost connection to the fallback is sent again to the fallback, never
    /// to the blocked primary.
    func testALostConnectionToTheFallbackRetriesTheFallback() async throws {
        state.enqueue(.failure(.timedOut))
        state.enqueue(.failure(.networkConnectionLost))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))

        let response = try await makeClient().ideas()

        XCTAssertEqual(response.ideas.map(\.id), ["idea-1"])
        XCTAssertEqual(hosts, ["primary.test", "fallback.test", "fallback.test"])
        XCTAssertEqual(primaryState, .failedOver)
    }

    // MARK: - No fallback

    /// `.custom(URL)` has no fallback: a failure that cannot connect is the
    /// one retry to the same host, a timeout is not sent again, and nothing is
    /// recorded about the host.
    func testCustomWithoutAFallbackBehavesAsBefore() async {
        let custom = Feedzzie.APIEnvironment.custom(primary)
        XCTAssertNil(custom.fallbackURL(.automatic))
        XCTAssertNil(Feedzzie.APIEnvironment.production.fallbackURL(.disabled))

        let client = makeClient(fallbackURL: custom.fallbackURL(.automatic))
        state.enqueue(.failure(.cannotConnectToHost))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        _ = try? await client.ideas()
        XCTAssertEqual(hosts, ["primary.test", "primary.test"])

        state.reset()
        state.enqueue(.failure(.timedOut))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        do {
            _ = try await client.ideas()
            XCTFail("should throw")
        } catch {}
        XCTAssertEqual(hosts, ["primary.test"])
        XCTAssertEqual(primaryState, .unknown)
    }

    func testProductionCarriesItsOwnFallbackAndACustomOneWins() {
        let production = Feedzzie.APIEnvironment.production
        XCTAssertEqual(production.fallbackURL(.automatic), Feedzzie.APIEnvironment.productionFallbackURL)
        XCTAssertEqual(production.fallbackURL(.custom(fallback)), fallback)
        XCTAssertEqual(Feedzzie.APIEnvironment.custom(primary).fallbackURL(.custom(fallback)), fallback)
    }

    /// `.production` carries Feedzzie's second hostname: the board moves to
    /// it when feedzzie.com cannot be reached, after the short first attempt.
    func testProductionFallsBackToItsSecondHostname() async throws {
        let production = Feedzzie.APIEnvironment.production
        let secondHost = URL(string: "https://feedzzie.tryhazlo.app")!
        XCTAssertEqual(Feedzzie.APIEnvironment.productionFallbackURL, secondHost)
        XCTAssertEqual(production.fallbackURL(.automatic), secondHost)
        XCTAssertNil(production.fallbackURL(.disabled))

        let board = FeedzzieAPIClient(
            baseURL: production.baseURL,
            apiKey: "fz_pub_test",
            bundleId: nil,
            session: session,
            fallbackURL: production.fallbackURL(.automatic),
            failover: failover,
            pause: { _ in }
        )
        state.enqueue(.failure(.cannotFindHost))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        let response = try await board.ideas()
        XCTAssertEqual(response.ideas.map(\.id), ["idea-1"])
        XCTAssertEqual(hosts, ["feedzzie.com", "feedzzie.tryhazlo.app"])
        XCTAssertEqual(timeouts.first, HostFailover.unknownPrimaryTimeout)
        XCTAssertEqual(
            failover.state(of: production.baseURL, fallback: secondHost, isRead: true),
            .failedOver
        )

        HostFailover.shared.forget(production.baseURL, fallback: secondHost)
        defer { HostFailover.shared.forget(production.baseURL, fallback: secondHost) }
        state.reset()
        state.enqueue(.failure(.cannotFindHost))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        let answered = await Feedzzie.isBoardReachable(apiKey: "fz_pub_test", environment: .production, session: session)
        XCTAssertTrue(answered)
        XCTAssertEqual(hosts, ["feedzzie.com", "feedzzie.tryhazlo.app"])
        XCTAssertEqual(timeouts, [HostFailover.unknownPrimaryTimeout, 5])
    }

    // MARK: - One state per pair of hosts

    /// Clients that share a primary but not its fallback neither read nor
    /// wipe each other's state.
    func testClientsWithAnotherFallbackKeepTheirOwnState() async throws {
        let other = URL(string: "https://other-fallback.test")!
        state.enqueue(.failure(.timedOut))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        _ = try await makeClient().ideas()
        XCTAssertEqual(primaryState, .failedOver)

        // Another fallback starts on the primary, whatever the first pair knows.
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        _ = try await makeClient(fallbackURL: other).ideas()
        XCTAssertEqual(hosts.last, "primary.test")
        XCTAssertEqual(failover.state(of: primary, fallback: other, isRead: true), .answered)

        // Its fallback failing does not send the first pair back to the primary.
        failover.failedOver(primary, fallback: other)
        state.enqueue(.failure(.cannotConnectToHost))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        _ = try await makeClient(fallbackURL: other).ideas()
        XCTAssertEqual(Array(hosts.suffix(2)), ["other-fallback.test", "primary.test"])

        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        _ = try await makeClient().ideas()
        XCTAssertEqual(hosts.last, "fallback.test")
        XCTAssertEqual(primaryState, .failedOver)
    }

    // MARK: - The board check

    func testTheBoardCheckAnswersThroughTheFallback() async {
        // A primary of its own: the check uses the process's shared state.
        let primary = URL(string: "https://check-\(UUID().uuidString.lowercased()).test")!
        state.enqueue(.failure(.cannotConnectToHost))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))

        let answered = await Feedzzie.isBoardReachable(
            apiKey: "fz_pub_test",
            environment: .custom(primary),
            fallback: .custom(fallback),
            session: session
        )

        XCTAssertTrue(answered)
        XCTAssertEqual(hosts, [primary.host!, "fallback.test"])
        XCTAssertEqual(HostFailover.shared.state(of: primary, fallback: fallback, isRead: true), .failedOver)
    }
}

/// A clock the tests move by hand.
///
/// `@unchecked Sendable`: `date` is guarded by `lock`.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 1_800_000_000)

    var now: Date { lock.withLock { date } }

    func advance(by seconds: TimeInterval) {
        lock.withLock { date += seconds }
    }
}
