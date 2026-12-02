import XCTest
@testable import Feedzzie

/// The fallback host through real sockets, no `URLProtocol`.
/// The primary is a local server that accepts each connection and never
/// answers, as a host whose packets an ISP drops; the fallback is a local
/// server that answers. It measures how long a call takes to recover, which is
/// what fixed ``HostFailover/unknownPrimaryTimeout``.
final class FailoverRealPathTests: XCTestCase {

    private let ideasJSON = """
    { "ideas": [{ "id": "idea-1", "title": "Dark mode", "description": null, "status": "open",
      "vote_count": 5, "comment_count": 0, "created_at": "2026-06-17T10:00:00.000Z", "topic": null }],
      "total": 1, "hasMore": false }
    """

    func testABlackholedPrimaryRecoversThroughTheFallback() async throws {
        let blackhole = try await LocalHTTPServer.start(.neverAnswer)
        let fallback = try await LocalHTTPServer.start(.answer(json: ideasJSON))
        let session = URLSession(configuration: .ephemeral)
        defer {
            session.invalidateAndCancel()
            blackhole.stop()
            fallback.stop()
        }
        let shortTimeout = HostFailover.unknownPrimaryTimeout

        // The board check (5 s timeout), as an app runs it before offering
        // the board. Each server has its own port, so its own shared state.
        var start = Date()
        let answered = await Feedzzie.isBoardReachable(
            apiKey: "fz_pub_test",
            environment: .custom(blackhole.baseURL),
            fallback: .custom(fallback.baseURL),
            session: session
        )
        let checkRecovery = Date().timeIntervalSince(start)
        XCTAssertTrue(answered)
        XCTAssertGreaterThanOrEqual(checkRecovery, shortTimeout - 0.5)
        XCTAssertLessThan(checkRecovery, shortTimeout + 2)

        // The board's own call (30 s timeout), against a primary it knows
        // nothing about: the short timeout, not 30 s.
        let failover = HostFailover()
        let board = FeedzzieAPIClient(
            baseURL: blackhole.baseURL,
            apiKey: "fz_pub_test",
            bundleId: nil,
            session: session,
            fallbackURL: fallback.baseURL,
            failover: failover
        )
        start = Date()
        let first = try await board.ideas()
        let boardRecovery = Date().timeIntervalSince(start)
        XCTAssertEqual(first.ideas.map(\.id), ["idea-1"])
        XCTAssertLessThan(boardRecovery, shortTimeout + 2)

        // The next call goes straight to the fallback.
        start = Date()
        _ = try await board.ideas()
        let nextCall = Date().timeIntervalSince(start)
        XCTAssertLessThan(nextCall, 1)
        XCTAssertEqual(failover.state(of: blackhole.baseURL, fallback: fallback.baseURL, isRead: true), .failedOver)

        let report = String(
            format: "FAILOVER_REAL_PATH short timeout %.0f s: board check recovered in %.2f s, "
                + "board call in %.2f s, next call %.3f s",
            shortTimeout, checkRecovery, boardRecovery, nextCall
        )
        print(report)
    }
}
