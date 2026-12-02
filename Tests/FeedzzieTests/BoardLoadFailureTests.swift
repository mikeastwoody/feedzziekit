import SwiftUI
import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.2.2: what the board says when its ideas cannot load even
/// after the client sent the request once more. Never an alert: an empty board
/// says why in place of its rows, with "Try again"; a board with ideas keeps
/// them with a discreet notice under its tabs. Alerts are for what the user
/// did (sending an idea, voting). Also the parts of the board's new chrome
/// that can be read without hosting it: the subtitle with the number of ideas,
/// the round "+", and the tabs' ink on their glass.
final class BoardLoadFailureTests: XCTestCase {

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

    /// A client with the default budget (a call sent again once) that does
    /// not wait before sending one again.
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
    private func makeVM() -> FeedbackListVM {
        FeedbackListVM(client: makeClient(), anonymousID: "anon-1")
    }

    /// One page of `GET /ideas` with these ids, `counts` and `hasMore`.
    private func page(_ ids: [String], all: Int? = nil, hasMore: Bool = false) -> MockResponse {
        let list = ids.map {
            #"""
            { "id": "\#($0)", "title": "Idea \#($0)", "description": null, "status": "open",
              "vote_count": 1, "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z", "topic": null }
            """#
        }.joined(separator: ",")
        let counts = all.map { #", "counts": { "all": \#($0), "open": \#($0) }"# } ?? ""
        return .json(statusCode: 200, string: #"""
        { "ideas": [\#(list)], "total": \#(ids.count), "hasMore": \#(hasMore),
          "pagination": { "page": 1, "per_page": 20, "total": \#(ids.count), "total_pages": 1, "has_more": \#(hasMore) }\#(counts) }
        """#)
    }

    private let noVotes = MockResponse.json(statusCode: 200, string: #"{ "votes": {} }"#)

    /// The connection lost on a request and on the one sent after it.
    private func enqueueConnectionLostTwice() {
        state.enqueue(.failure(.networkConnectionLost))
        state.enqueue(.failure(.networkConnectionLost))
    }

    private var requestedPages: [String] {
        state.capturedRequests
            .filter { $0.url?.path == "/api/widget/ideas" && $0.httpMethod == "GET" }
            .compactMap { request in
                request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
                    .queryItems?.first { $0.name == "page" }?.value
            }
    }

    // MARK: - The client

    /// The connection failures that pass by themselves are sent once more;
    /// a timeout (the server is already slow), a cancelled request, or
    /// anything that is not a connection failure, is not.
    func testOnlyConnectionFailuresThatPassAreTransient() {
        for code in [URLError.Code.networkConnectionLost, .notConnectedToInternet,
                     .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed] {
            XCTAssertTrue(FeedzzieAPIClient.isTransient(URLError(code)), "\(code)")
        }
        for code in [URLError.Code.timedOut, .cancelled, .badURL, .secureConnectionFailed, .userAuthenticationRequired] {
            XCTAssertFalse(FeedzzieAPIClient.isTransient(URLError(code)), "\(code)")
        }
        XCTAssertFalse(FeedzzieAPIClient.isTransient(FeedzzieError.server(statusCode: 503, message: nil)))
        XCTAssertFalse(FeedzzieAPIClient.isTransient(CancellationError()))
    }

    /// A read is sent once more, never twice more: a connection that keeps
    /// failing ends in the network error after two requests.
    func testAReadIsSentAgainOnlyOnce() async {
        let client = makeClient()
        enqueueConnectionLostTwice()
        state.enqueue(page(["a"]))

        do {
            _ = try await client.ideas()
            XCTFail("the second failure is the answer")
        } catch let error as FeedzzieError {
            guard case .network = error else { return XCTFail("\(error)") }
        } catch {
            XCTFail("\(error)")
        }
        XCTAssertEqual(state.requestCount, 2)
    }

    /// A write is never sent twice: the server may have received it. Sending
    /// an idea, voting and removing a vote each fail at once.
    func testAWriteIsNeverSentAgain() async {
        let client = makeClient()
        let writes: [(String, () async throws -> Void)] = [
            ("postIdea", { _ = try await client.postIdea(title: "A", anonymousId: "anon-1") }),
            ("vote", { _ = try await client.vote(ideaId: "a", anonymousId: "anon-1") }),
            ("unvote", { try await client.unvote(ideaId: "a", anonymousId: "anon-1") }),
        ]
        for (name, write) in writes {
            state.reset()
            state.enqueue(.failure(.networkConnectionLost))
            state.enqueue(.json(statusCode: 201, string: "{}"))
            do {
                try await write()
                XCTFail("\(name): the failure is the answer")
            } catch {}
            XCTAssertEqual(state.requestCount, 1, name)
        }
    }

    /// A connection failure that does not pass by itself is not sent again.
    func testAFailureThatDoesNotPassIsNotSentAgain() async {
        let client = makeClient()
        state.enqueue(.failure(.secureConnectionFailed))
        state.enqueue(page(["a"]))

        _ = try? await client.ideas()

        XCTAssertEqual(state.requestCount, 1)
    }

    // MARK: - An empty board

    /// An empty board that cannot load says why, in the SDK's own words
    /// ("Check your connection and try again."), never the English "Network
    /// error:" nor an `NSURLErrorDomain` code, and no alert.
    @MainActor
    func testAnEmptyBoardThatCannotLoadSaysWhyWithNoAlert() async {
        let vm = makeVM()
        enqueueConnectionLostTwice()

        await vm.loadInitial()

        XCTAssertTrue(vm.ideas.isEmpty)
        XCTAssertNil(vm.errorMessage, "no alert")
        XCTAssertEqual(vm.loadErrorMessage, FZStrings.string("feedzzie.list.loadError.connection"))
        XCTAssertFalse(vm.isLoadingInitial)
    }

    /// "Try again" on an empty board loads it, and the failure goes.
    @MainActor
    func testTryAgainLoadsAnEmptyBoard() async {
        let vm = makeVM()
        enqueueConnectionLostTwice()
        await vm.loadInitial()
        XCTAssertNotNil(vm.loadErrorMessage)

        state.enqueue(page(["a"]))
        state.enqueue(noVotes)
        await vm.retryLoad()

        XCTAssertEqual(vm.ideas.map(\.id), ["a"])
        XCTAssertNil(vm.loadErrorMessage)
    }

    /// A status tab with no idea known whose ideas cannot load is the empty
    /// board with its failure, never another tab's ideas; "Try again" asks
    /// for that tab again. The board is longer than one page, so the tab
    /// loads its own: since 0.3.5 a board whose "All" fits one page sends
    /// nothing for a tab, and a tab with ideas known keeps them with the
    /// notice (``BoardReloadTests``).
    @MainActor
    func testATabThatCannotLoadIsTriedAgainForItsStatus() async {
        let vm = makeVM()
        state.enqueue(page(["a"], hasMore: true))
        state.enqueue(noVotes)
        await vm.loadInitial()

        enqueueConnectionLostTwice()
        await vm.setStatusFilter(.planned)
        // Until 0.3.4 every new tab started empty; since 0.3.5 only a tab
        // with no idea known is, as "Planned" is here ("a" is open).
        XCTAssertTrue(vm.ideas.isEmpty, "no planned idea is known: the failure, not the open ones")
        XCTAssertNotNil(vm.loadErrorMessage)

        state.enqueue(page([]))
        await vm.retryLoad()

        let last = state.capturedRequests.last { $0.url?.path == "/api/widget/ideas" }
        XCTAssertEqual(last?.url?.query?.contains("status=planned"), true)
        XCTAssertNil(vm.loadErrorMessage)
    }

    // MARK: - A board with ideas

    /// A reload that fails keeps the ideas, says so in the notice, and
    /// "Try again" reloads the board.
    @MainActor
    func testAFailedReloadKeepsTheIdeasAndTryAgainReloads() async {
        let vm = makeVM()
        state.enqueue(page(["a"], all: 1))
        state.enqueue(noVotes)
        await vm.loadInitial()

        enqueueConnectionLostTwice()
        await vm.loadInitial()
        XCTAssertEqual(vm.ideas.map(\.id), ["a"])
        XCTAssertNotNil(vm.loadErrorMessage)
        XCTAssertNil(vm.errorMessage)

        state.enqueue(page(["b", "a"], all: 2))
        state.enqueue(noVotes)
        await vm.retryLoad()

        XCTAssertEqual(vm.ideas.map(\.id), ["b", "a"])
        XCTAssertNil(vm.loadErrorMessage)
        XCTAssertEqual(requestedPages, ["1", "1", "1", "1"])
    }

    /// A next page that fails keeps the board and its pages to load;
    /// "Try again" asks for that page again, not the first.
    @MainActor
    func testAFailedNextPageIsTriedAgainItself() async {
        let vm = makeVM()
        state.enqueue(page(["a"], hasMore: true))
        state.enqueue(noVotes)
        await vm.loadInitial()

        enqueueConnectionLostTwice()
        await vm.loadMore()
        XCTAssertEqual(vm.ideas.map(\.id), ["a"])
        XCTAssertTrue(vm.hasMore)
        XCTAssertNotNil(vm.loadErrorMessage)
        XCTAssertNil(vm.errorMessage)

        state.enqueue(page(["b"]))
        state.enqueue(noVotes)
        await vm.retryLoad()

        XCTAssertEqual(vm.ideas.map(\.id), ["a", "b"])
        XCTAssertNil(vm.loadErrorMessage)
        XCTAssertEqual(requestedPages, ["1", "2", "2", "2"])
    }

    /// A vote the server refuses is what the user did: it still raises the
    /// alert, and is no failed load. Since 0.3.4 a vote that gets no answer
    /// (a lost connection) raises none: it stays cast and is sent again later
    /// (`UnsentWritesTests`).
    @MainActor
    func testAFailedVoteStillRaisesTheAlert() async {
        let vm = makeVM()
        state.enqueue(page(["a"]))
        state.enqueue(noVotes)
        await vm.loadInitial()

        state.enqueue(.json(statusCode: 403, string: #"{ "error": "Anonymous votes are turned off" }"#))
        await vm.toggleVote(vm.ideas[0])

        XCTAssertNotNil(vm.errorMessage)
        XCTAssertNil(vm.loadErrorMessage)
        XCTAssertFalse(vm.hasVoted(vm.ideas[0]), "rolled back")

        state.enqueue(.failure(.networkConnectionLost))
        await vm.toggleVote(vm.ideas[0])

        XCTAssertNil(vm.loadErrorMessage)
        XCTAssertTrue(vm.hasVoted(vm.ideas[0]), "no answer: it stays cast")
    }

    /// The notice is a capsule up to xxxLarge and a rounded rectangle at the
    /// accessibility text sizes, where several lines would make a capsule an
    /// oval.
    @MainActor
    func testTheNoticeIsARoundedRectangleAtTheAccessibilitySizes() {
        for size in [DynamicTypeSize.xSmall, .large, .xxxLarge] {
            XCTAssertFalse(FZLoadFailureNotice.isRoundedRectangle(at: size), "\(size)")
        }
        for size in [DynamicTypeSize.accessibility1, .accessibility2, .accessibility5] {
            XCTAssertTrue(FZLoadFailureNotice.isRoundedRectangle(at: size), "\(size)")
        }
    }

    // MARK: - The title's subtitle

    /// The subtitle under the title says how many ideas the board has in all,
    /// from the server's counts; none without them.
    @MainActor
    func testTheSubtitleCountsTheIdeasOfTheBoard() async {
        let vm = makeVM()
        XCTAssertNil(vm.ideaCountSubtitle, "nothing loaded")

        state.enqueue(page(["a"], all: 12))
        state.enqueue(noVotes)
        await vm.loadInitial()
        XCTAssertEqual(vm.ideaCountSubtitle, FZStrings.format("feedzzie.list.ideaCount", 12))

        let older = makeVM()
        state.enqueue(page(["a"]))
        state.enqueue(noVotes)
        await older.loadInitial()
        XCTAssertNil(older.ideaCountSubtitle, "a server without counts")
    }

    // MARK: - The "+"

    /// The round "+" says "Suggest an idea" to VoiceOver and keeps the
    /// board's identifier, on both branches.
    @MainActor
    func testTheNewIdeaButtonIsNamedForVoiceOver() {
        for isModernOS in [false, true] {
            let button = FZNewIdeaButton(title: "Suggest an idea", tint: .indigo, isModernOS: isModernOS) {}
            XCTAssertEqual(button.title, "Suggest an idea")
            XCTAssertTrue(reflectedValues(of: Image.self, in: button.body).contains(Image(systemName: "plus")), "\(isModernOS)")
        }
    }

    #if os(iOS)
    /// The "+" is round and at least 44 pt, and stops growing at xxxLarge.
    @MainActor
    func testTheNewIdeaButtonIsRoundAndStopsGrowingAtXXXLarge() throws {
        func size(_ dynamicType: DynamicTypeSize) throws -> (width: Int, height: Int) {
            let renderer = ImageRenderer(content: FZNewIdeaButton(title: "Suggest an idea", tint: .indigo, isModernOS: false) {}
                .fixedSize()
                .dynamicTypeSize(dynamicType))
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.cgImage, "\(dynamicType)")
            return (image.width, image.height)
        }
        let large = try size(.large)
        XCTAssertGreaterThanOrEqual(large.width, 44)
        XCTAssertGreaterThanOrEqual(large.height, 44)
        XCTAssertLessThanOrEqual(abs(large.width - large.height), 1, "round: \(large)")
        let xxxLarge = try size(.xxxLarge)
        XCTAssertGreaterThanOrEqual(xxxLarge.height, large.height)
        for dynamicType in [DynamicTypeSize.accessibility1, .accessibility5] {
            let grown = try size(dynamicType)
            XCTAssertEqual(grown.width, xxxLarge.width, "\(dynamicType)")
            XCTAssertEqual(grown.height, xxxLarge.height, "\(dynamicType)")
        }
    }
    #endif

    // MARK: - The tabs on glass

    /// Every tab writes its name in the primary ink on its glass, the chosen
    /// one in semibold: no white on a fill any more.
    @MainActor
    func testEveryTabWritesItsNameInThePrimaryInk() {
        for isSelected in [false, true] {
            for isModernOS in [false, true] {
                let chip = FZStatusTabChip(
                    tab: FZStatusTab(status: .planned, count: 3), isSelected: isSelected, tint: .indigo, isModernOS: isModernOS
                ) {}
                let colors = reflectedValues(of: Color.self, in: chip.body)
                XCTAssertTrue(colors.contains(.primary), "selected \(isSelected), modern \(isModernOS)")
                XCTAssertFalse(colors.contains(FZFilledInk.ink), "selected \(isSelected), modern \(isModernOS)")
            }
        }
    }
}
