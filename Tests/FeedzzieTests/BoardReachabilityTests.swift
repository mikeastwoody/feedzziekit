import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.3.0: `Feedzzie.isBoardReachable`, the check an app runs before
/// offering the board, now that the API client is internal: the board's first
/// idea, with a 5 s timeout and one retry at most, under the rules of 0.2.2.
final class BoardReachabilityTests: XCTestCase {

    private var state: MockURLProtocolState!
    private var session: URLSession!
    private let environment = Feedzzie.APIEnvironment.custom(URL(string: "https://feedzzie.test")!)

    private let ideasJSON = """
    { "ideas": [{ "id": "idea-1", "title": "Dark mode", "description": null, "status": "open",
      "vote_count": 5, "comment_count": 0, "created_at": "2026-06-17T10:00:00.000Z", "topic": null }],
      "total": 1, "hasMore": false }
    """

    override func setUp() {
        super.setUp()
        state = MockURLProtocolState()
        session = URLSession(configuration: state.makeConfiguration())
        MainActor.assumeIsolated { Feedzzie.reset() }
    }

    override func tearDown() {
        session.invalidateAndCancel()
        session = nil
        state.unregister()
        state = nil
        super.tearDown()
    }

    private func check(apiKey: String = "fz_pub_test") async -> Bool {
        await Feedzzie.isBoardReachable(apiKey: apiKey, environment: environment, session: session)
    }

    // MARK: - The answer

    func testTrueWhenTheServerAnswers() async {
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        let answered = await check()
        XCTAssertTrue(answered)
        XCTAssertEqual(state.requestCount, 1)
    }

    /// A board whose first idea does not read still answers.
    func testTrueWhenTheFirstIdeaDoesNotRead() async {
        state.enqueue(.json(statusCode: 200, string: #"""
        { "ideas": [{ "id": "idea-1", "title": "Dark mode", "status": "open", "created_at": "2026-06-17 10:00:00" }],
          "total": 1, "hasMore": false }
        """#))
        let answered = await check()
        XCTAssertTrue(answered)
        XCTAssertEqual(state.requestCount, 1)
    }

    func testFalseOn401WithNoRetry() async {
        state.enqueue(.json(statusCode: 401, string: #"{ "error": "Invalid API key" }"#))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        let answered = await check()
        XCTAssertFalse(answered)
        XCTAssertEqual(state.requestCount, 1)
    }

    // MARK: - The one retry

    func testOneRetryAfterALostConnection() async {
        state.enqueue(.failure(.networkConnectionLost))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        let answered = await check()
        XCTAssertTrue(answered)
        XCTAssertEqual(state.requestCount, 2)
    }

    func testNothingIsSentAThirdTime() async {
        state.enqueue(.failure(.networkConnectionLost))
        state.enqueue(.failure(.networkConnectionLost))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        let answered = await check()
        XCTAssertFalse(answered)
        XCTAssertEqual(state.requestCount, 2)
    }

    func testNoRetryAfterATimeout() async {
        state.enqueue(.failure(.timedOut))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        let answered = await check()
        XCTAssertFalse(answered)
        XCTAssertEqual(state.requestCount, 1)
    }

    func testOneRetryAfterAServerError() async {
        state.enqueue(.json(statusCode: 503, string: #"{ "error": "Down" }"#))
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        let answered = await check()
        XCTAssertTrue(answered)
        XCTAssertEqual(state.requestCount, 2)
    }

    // MARK: - The request

    func testTheRequestIsTheBoardsFirstIdeaWithAFiveSecondTimeout() async throws {
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        _ = await check()

        let request = try XCTUnwrap(state.capturedRequests.first)
        let url = try XCTUnwrap(request.url)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(url.host, "feedzzie.test")
        XCTAssertEqual(url.path, "/api/widget/ideas")
        XCTAssertEqual(query, [URLQueryItem(name: "page", value: "1"), URLQueryItem(name: "per_page", value: "1")])
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Feedzzie-Key"), "fz_pub_test")
        XCTAssertEqual(request.timeoutInterval, 5)
    }

    func testTheRandomIDIsNeverSent() async throws {
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        _ = await check()

        let request = try XCTUnwrap(state.capturedRequests.first)
        XCTAssertFalse(try XCTUnwrap(request.url?.absoluteString).lowercased().contains("anon"))
        XCTAssertNil(request.httpBody)
        let headers = (request.allHTTPHeaderFields ?? [:]).keys.map { $0.lowercased() }
        XCTAssertFalse(headers.contains { $0.contains("anon") }, "\(headers)")
    }

    /// A secret key must not leave the app, and the board could not open with
    /// it: `configure` rejects it.
    func testASecretKeyIsNeverSent() async {
        let answered = await check(apiKey: "fz_live_abc123")
        XCTAssertFalse(answered)
        XCTAssertEqual(state.requestCount, 0)
    }

    // MARK: - Where it runs

    func testItNeedsNoConfigure() async {
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        let answered = await check()
        let configured = await MainActor.run { Feedzzie.runtime != nil }
        XCTAssertTrue(answered)
        XCTAssertFalse(configured)
    }

    /// With the main thread held, a check that needed the main actor could
    /// never end.
    @MainActor
    func testItRunsOffTheMainActor() {
        final class Answer: @unchecked Sendable {
            var value: Bool?
        }
        state.enqueue(.json(statusCode: 200, string: ideasJSON))
        let answer = Answer()
        let finished = DispatchSemaphore(value: 0)
        let session: URLSession = self.session
        let environment = self.environment

        Task.detached {
            answer.value = await Feedzzie.isBoardReachable(apiKey: "fz_pub_test", environment: environment, session: session)
            finished.signal()
        }

        XCTAssertEqual(finished.wait(timeout: .now() + 5), .success, "it waited for the main actor")
        XCTAssertEqual(answer.value, true)
    }
}
