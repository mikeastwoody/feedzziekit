import SwiftUI
import XCTest
#if canImport(UIKit)
import UIKit
#endif
@testable import Feedzzie

/// FeedzzieKit 0.2.0: the board's status filter is a row of tabs under its
/// title ("All", "Open", "Planned", …), each with its number from the server's
/// `counts`, and its order (most voted or most recent) is a menu in the bar.
/// An idea the user sent that awaits review stays on top of "All" with a
/// dashed "Yours" where the vote would be.
@available(iOS 17, macOS 14, *)
final class StatusTabsTests: XCTestCase {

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
    private func makeVM(maxRetries: Int = 0) -> FeedbackListVM {
        let client = FeedzzieAPIClient(
            baseURL: URL(string: "https://feedzzie.test")!,
            apiKey: "fz_pub_test",
            configuration: state.makeConfiguration(),
            maxRetries: maxRetries
        )
        return FeedbackListVM(client: client, anonymousID: "anon-1")
    }

    /// The `counts` of the contract: `all` and one key per status, as the
    /// server writes them.
    private let countsJSON = #"""
    { "all": 12, "open": 5, "under_consideration": 0, "planned": 3, "in_progress": 2,
      "shipped": 2, "closed": 0 }
    """#

    /// One page of `GET /ideas` with these ids and statuses, and `counts`
    /// when given.
    private func pageJSON(_ ideas: [(id: String, status: String)], counts: String? = nil, hasMore: Bool = false) -> String {
        let list = ideas.map {
            #"""
            { "id": "\#($0.id)", "title": "Idea \#($0.id)", "description": null, "status": "\#($0.status)",
              "vote_count": 1, "comment_count": 0, "created_at": "2026-10-20T10:00:00.000Z", "topic": null }
            """#
        }.joined(separator: ",")
        let countsField = counts.map { #", "counts": \#($0)"# } ?? ""
        return #"""
        { "ideas": [\#(list)], "total": \#(ideas.count), "hasMore": \#(hasMore),
          "pagination": { "page": 1, "per_page": 20, "total": \#(ideas.count), "total_pages": 1, "has_more": \#(hasMore) }\#(countsField) }
        """#
    }

    private let noVotesJSON = #"{ "votes": {} }"#

    private var ideasRequests: [URLRequest] {
        state.capturedRequests.filter { $0.url?.path == "/api/widget/ideas" && $0.httpMethod == "GET" }
    }

    private func query(_ request: URLRequest?) -> [String: String] {
        let items = request?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { _, last in last }
    }

    // MARK: - Counts on the wire

    /// The SDK decodes with `.convertFromSnakeCase`, which also rewrites the
    /// keys of `counts`; each still lands on its status, and a status the SDK
    /// does not know keeps its number under `unknown`.
    func testCountsDecodeEveryStatusFromTheIdeasResponse() throws {
        let response = try FeedzzieAPIClient.makeDecoder().decode(IdeasResponse.self, from: Data(pageJSON([], counts: #"""
        { "all": 9, "open": 2, "under_consideration": 1, "planned": 3, "in_progress": 1, "shipped": 1,
          "closed": 0, "unlikely_to_build": 1, "needs_info": 0 }
        """#).utf8))
        let counts = try XCTUnwrap(response.counts)
        XCTAssertEqual(counts.all, 9)
        XCTAssertEqual(counts.byStatus, [
            .open: 2, .underConsideration: 1, .planned: 3, .inProgress: 1, .shipped: 1,
            .closed: 0, .unlikelyToBuild: 1, .unknown("needs_info"): 0,
        ])
    }

    func testAServerWithoutCountsLeavesThemOut() throws {
        let response = try FeedzzieAPIClient.makeDecoder().decode(IdeasResponse.self, from: Data(pageJSON([("a", "open")]).utf8))
        XCTAssertNil(response.counts)
    }

    func testPlannedIsAStatusOfItsOwn() {
        XCTAssertEqual(IdeaStatus(rawValue: "planned"), .planned)
        XCTAssertEqual(IdeaStatus.planned.rawValue, "planned")
    }

    // MARK: - The tabs

    /// With counts: "All", "Open", "Planned", "In progress" and "Shipped", in
    /// that order, each with its number.
    @MainActor
    func testTheTabsAreAllAndTheFlowWithTheirNumbers() throws {
        let counts = try FeedzzieAPIClient.makeDecoder().decode(IdeaCounts.self, from: Data(countsJSON.utf8))
        let tabs = FZStatusTab.tabs(for: counts)

        XCTAssertEqual(tabs.map(\.id), ["all", "open", "planned", "in_progress", "shipped"])
        XCTAssertEqual(tabs.map(\.count), [12, 5, 3, 2, 2])
        XCTAssertEqual(tabs[0].title, FZStrings.format("feedzzie.tab.count", FZStrings.string("feedzzie.filter.all"), 12))
        XCTAssertEqual(tabs[2].title, FZStrings.format("feedzzie.tab.count", FZStrings.string("feedzzie.tab.planned"), 3))
    }

    /// Without counts (an older server) the tabs are the same, with no numbers
    /// and nothing asked for them.
    @MainActor
    func testWithoutCountsTheTabsHaveNoNumbers() {
        let tabs = FZStatusTab.tabs(for: nil)
        XCTAssertEqual(tabs.map(\.status), [nil] + IdeaStatus.flow)
        XCTAssertTrue(tabs.allSatisfy { $0.count == nil })
        XCTAssertEqual(tabs[1].title, FZStrings.string("feedzzie.tab.open"))
    }

    /// Ideas in any other status, even many, get no tab: they show under
    /// "All" alone, which counts them.
    @MainActor
    func testOtherStatusesGetNoTab() {
        let counts = IdeaCounts(all: 10, byStatus: [
            .open: 4, .underConsideration: 2, .closed: 1, .unlikelyToBuild: 2, .unknown("needs_info"): 1,
        ])
        let tabs = FZStatusTab.tabs(for: counts)
        XCTAssertEqual(tabs.map(\.id), ["all", "open", "planned", "in_progress", "shipped"])
        XCTAssertEqual(tabs.first?.count, 10)
    }

    /// Every tab has a name in every language, not its raw status.
    @MainActor
    func testEveryTabHasItsOwnName() {
        for tab in FZStatusTab.tabs(for: nil) {
            XCTAssertFalse(tab.name.hasPrefix("feedzzie."), "\(tab.id): \(tab.name)")
        }
    }

    // MARK: - The board

    /// A page brings the tabs' numbers; a server without them leaves the tabs
    /// without numbers. The board is longer than one page, so the tab loads
    /// its own: since 0.3.5 a board whose "All" fits one page sends nothing
    /// for a tab (``BoardReloadTests``).
    @MainActor
    func testTheBoardTakesItsNumbersFromThePage() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: pageJSON([("a", "open")], counts: countsJSON, hasMore: true)))
        state.enqueue(.json(statusCode: 200, string: noVotesJSON))
        await vm.loadInitial()
        XCTAssertEqual(vm.counts?.all, 12)
        XCTAssertEqual(vm.statusTabs.first { $0.status == .planned }?.count, 3)

        state.enqueue(.json(statusCode: 200, string: pageJSON([("a", "open")])))
        await vm.setStatusFilter(.open)
        XCTAssertNil(vm.counts)
        XCTAssertTrue(vm.statusTabs.allSatisfy { $0.count == nil })
    }

    /// "All" lists the ideas of every status, under the same five tabs.
    @MainActor
    func testAllListsTheIdeasOfOtherStatusesUnderTheSameTabs() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: pageJSON([("u", "under_consideration"), ("c", "closed")], counts: countsJSON)))
        state.enqueue(.json(statusCode: 200, string: noVotesJSON))
        await vm.loadInitial()
        XCTAssertEqual(vm.ideas.map(\.status), [.underConsideration, .closed])
        XCTAssertEqual(vm.statusTabs.map(\.id), ["all", "open", "planned", "in_progress", "shipped"])
    }

    /// A tab is the status filter: it asks for its status, and "All" for none.
    @MainActor
    func testATabAsksForItsStatus() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: pageJSON([("p", "planned")], counts: countsJSON)))
        await vm.setStatusFilter(.planned)
        XCTAssertEqual(query(ideasRequests.last)["status"], "planned")
        XCTAssertEqual(vm.ideas.map(\.status), [.planned])

        state.enqueue(.json(statusCode: 200, string: pageJSON([("a", "open")], counts: countsJSON)))
        await vm.setStatusFilter(nil)
        XCTAssertNil(query(ideasRequests.last)["status"])
    }

    /// A tab chosen while the board is still loading shows its own ideas,
    /// never the ones of the load before it, which arrive late and are dropped.
    @MainActor
    func testATabChosenWhileLoadingDropsTheEarlierPage() async throws {
        let vm = makeVM(maxRetries: 1)
        // The first load waits to retry; meanwhile the "Shipped" tab loads.
        state.enqueue(MockResponse(statusCode: 429, headers: ["Retry-After": "0.3"]))
        state.enqueue(.json(statusCode: 200, string: pageJSON([("s1", "shipped")], counts: countsJSON)))
        state.enqueue(.json(statusCode: 200, string: noVotesJSON))
        state.enqueue(.json(statusCode: 200, string: pageJSON([("a1", "open"), ("a2", "open")], counts: countsJSON)))

        let first = Task { await vm.loadInitial() }
        for _ in 0..<2_000 where state.requestCount < 1 {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        await vm.setStatusFilter(.shipped)
        await first.value

        XCTAssertEqual(state.requestCount, 4, "the earlier page did arrive")
        XCTAssertEqual(vm.statusFilter, .shipped)
        XCTAssertEqual(vm.ideas.map(\.id), ["s1"], "only the open tab's ideas")
        XCTAssertFalse(vm.isLoadingInitial)
    }

    /// A load cancelled before it ends, as when the board's view goes away
    /// under a pushed detail, leaves the ideas shown and says nothing.
    @MainActor
    func testACancelledLoadKeepsTheIdeasAndSaysNothing() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: pageJSON([("a", "open")], counts: countsJSON)))
        state.enqueue(.json(statusCode: 200, string: noVotesJSON))
        await vm.loadInitial()
        XCTAssertEqual(vm.ideas.map(\.id), ["a"])

        let reload = Task { await vm.loadInitial() }
        reload.cancel()
        await reload.value

        XCTAssertEqual(vm.ideas.map(\.id), ["a"], "the ideas stay")
        XCTAssertNil(vm.errorMessage, "a cancelled load is no failure")
        XCTAssertNil(vm.loadErrorMessage, "a cancelled load is no failure")
        XCTAssertFalse(vm.isLoadingInitial)
    }

    /// A page load cancelled before it ends keeps the board, and the pages
    /// still to load, and says nothing.
    @MainActor
    func testACancelledPageLoadKeepsTheBoardAndSaysNothing() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: pageJSON([("a", "open")], counts: countsJSON, hasMore: true)))
        state.enqueue(.json(statusCode: 200, string: noVotesJSON))
        await vm.loadInitial()
        XCTAssertTrue(vm.hasMore)

        let more = Task { await vm.loadMore() }
        more.cancel()
        await more.value

        XCTAssertEqual(vm.ideas.map(\.id), ["a"])
        XCTAssertTrue(vm.hasMore)
        XCTAssertNil(vm.errorMessage, "a cancelled page load is no failure")
        XCTAssertNil(vm.loadErrorMessage, "a cancelled page load is no failure")
        XCTAssertFalse(vm.isLoadingMore)
    }

    // MARK: - The order

    /// "Most recent" asks for `sort=recent`; "Most voted" asks for no order,
    /// the server's own. The order keeps the open tab.
    @MainActor
    func testTheOrderAsksForRecentOrForTheServersOwn() async {
        let vm = makeVM()
        XCTAssertEqual(vm.sort, .top)

        state.enqueue(.json(statusCode: 200, string: pageJSON([("p", "planned")], counts: countsJSON)))
        await vm.setStatusFilter(.planned)
        XCTAssertNil(query(ideasRequests.last)["sort"], "most voted is the default order")

        state.enqueue(.json(statusCode: 200, string: pageJSON([("p", "planned")], counts: countsJSON)))
        await vm.setSort(.recent)
        XCTAssertEqual(vm.sort, .recent)
        XCTAssertEqual(query(ideasRequests.last)["sort"], "recent")
        XCTAssertEqual(query(ideasRequests.last)["status"], "planned")
        XCTAssertEqual(query(ideasRequests.last)["page"], "1")

        // "Most voted" again, on a tab not shown in that order yet. Until
        // 0.3.7 going back to "Planned" by "Most voted" loaded it again; from
        // 0.3.8 a tab and order shown less than a minute ago sends nothing.
        state.enqueue(.json(statusCode: 200, string: pageJSON([("s", "shipped")], counts: countsJSON)))
        await vm.setStatusFilter(.shipped)
        XCTAssertEqual(query(ideasRequests.last)["sort"], "recent")
        state.enqueue(.json(statusCode: 200, string: pageJSON([("s", "shipped")], counts: countsJSON)))
        await vm.setSort(.top)
        XCTAssertEqual(query(ideasRequests.last)["status"], "shipped")
        XCTAssertNil(query(ideasRequests.last)["sort"])
    }

    /// The order changes nothing the server counts: the tabs keep the numbers
    /// it sends.
    @MainActor
    func testTheOrderKeepsTheNumbers() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: pageJSON([("a", "open")], counts: countsJSON)))
        await vm.setSort(.recent)
        XCTAssertEqual(vm.counts?.all, 12)
        XCTAssertEqual(vm.statusTabs.first?.count, 12)
    }

    // MARK: - A new idea

    /// An idea public at once counts in "All" and its status, and joins the
    /// rows only when its tab, or "All", is open.
    @MainActor
    func testANewPublicIdeaCountsAndShowsOnlyInItsTabs() async {
        let vm = makeVM()
        state.enqueue(.json(statusCode: 200, string: pageJSON([("s1", "shipped")], counts: countsJSON)))
        await vm.setStatusFilter(.shipped)

        state.enqueue(.json(statusCode: 201, string: #"""
        { "idea": { "id": "new-1", "title": "Widgets", "description": null, "status": "open",
          "vote_count": 0, "comment_count": 0, "created_at": "2026-10-27T10:00:00.000Z", "topic": null } }
        """#))
        let created = await vm.submitIdea(title: "Widgets", description: nil, email: nil)
        XCTAssertNotNil(created)
        XCTAssertEqual(vm.ideas.map(\.id), ["s1"], "not on the Shipped tab")
        XCTAssertEqual(vm.counts?.all, 13)
        XCTAssertEqual(vm.counts?.count(for: .open), 6)
    }

    // MARK: - The idea in review

    /// The row of an idea awaiting review: "Yours" in the vote's place, its
    /// title and description, and "In review"; no vote.
    @MainActor
    func testTheRowOfAnIdeaInReviewHasNoVote() {
        let pending = PendingIdea(id: "new-1", title: "Widgets", description: "On the lock screen", submittedAt: .now)
        let row = PendingIdeaRow(idea: pending).body
        let texts = reflectedStrings(in: row)

        XCTAssertEqual(texts, [FZStrings.string("feedzzie.ideas.yours"), "Widgets", "On the lock screen"])
        XCTAssertEqual(reflectedValues(of: FZInReviewLabel.self, in: row).count, 1)
        XCTAssertTrue(reflectedValues(of: VoteButton.self, in: row).isEmpty)
        XCTAssertEqual(reflectedStrings(in: FZInReviewLabel().body), [FZStrings.string("feedzzie.ideas.inReview")])
    }

    // MARK: - Colour

    /// Every status label, and "In review", reaches 4.5:1 on its own fill in
    /// light and in dark, whatever the host's accent; and the dynamic colours
    /// draw those values.
    @MainActor
    func testEveryLabelReadsOnItsFill() throws {
        let labels = (IdeaStatus.flow + [.underConsideration, .closed, .unlikelyToBuild, .unknown("needs_info")])
            .map { ("\($0)", FZPalette.label(for: $0)) } + [("in review", FZPalette.inReview)]
        for (name, colors) in labels {
            XCTAssertGreaterThanOrEqual(colors.lightInk.contrastRatio(with: colors.lightFill), 4.5, "\(name) light")
            XCTAssertGreaterThanOrEqual(colors.darkInk.contrastRatio(with: colors.darkFill), 4.5, "\(name) dark")
            let lightInk = try XCTUnwrap(FZRGB(colors.ink, scheme: .light, contrast: .standard))
            let darkFill = try XCTUnwrap(FZRGB(colors.fill, scheme: .dark, contrast: .standard))
            XCTAssertTrue(isClose(lightInk, colors.lightInk), "\(name) draws its light ink")
            XCTAssertTrue(isClose(darkFill, colors.darkFill), "\(name) draws its dark fill")
        }
    }

    /// FeedzzieKit 0.2.1: the quiet fill under a vote not cast (and, until
    /// 0.2.2 put the tabs on glass, a tab not chosen) shows on the screen's
    /// background and on a sheet's raised one,
    /// in light and in dark, with and without Increase Contrast, and the
    /// primary ink reaches 7:1 on it on each. In 0.2.0 it was an opaque
    /// #1C1C1E in dark: a sheet's own background, so it vanished there. On
    /// the screen it draws as it did, #E9E9EB on white and #1C1C1E on black.
    @MainActor
    func testTheQuietFillShowsOnTheScreenAndOnASheet() throws {
        #if canImport(UIKit)
        for style in [UIUserInterfaceStyle.light, .dark] {
            for level in [UIUserInterfaceLevel.base, .elevated] {
                for contrast in [UIAccessibilityContrast.normal, .high] {
                    let name = "\(style == .dark ? "dark" : "light"), \(level == .elevated ? "sheet" : "screen"), "
                        + (contrast == .high ? "Increase Contrast" : "standard")
                    let traits = UITraitCollection { traits in
                        traits.userInterfaceStyle = style
                        traits.userInterfaceLevel = level
                        traits.accessibilityContrast = contrast
                    }
                    let background = try XCTUnwrap(drawn(.systemBackground, over: nil, traits), name)
                    let fill = try XCTUnwrap(drawn(UIColor(FZPalette.quietFill), over: background, traits), name)
                    let ink = try XCTUnwrap(drawn(.label, over: fill, traits), name)
                    XCTAssertGreaterThanOrEqual(fill.contrastRatio(with: background), 1.15, "\(name): the fill shows")
                    XCTAssertGreaterThanOrEqual(ink.contrastRatio(with: fill), 7, "\(name): the ink reads on it")
                    if level == .base, contrast == .normal {
                        let before = FZRGB(rgb: style == .dark ? 0x1C1C1E : 0xE9E9EB)
                        XCTAssertTrue(isClose(fill, before), "\(name): \(fill), as in 0.2.0")
                    }
                }
            }
        }
        #else
        let quietLight = try XCTUnwrap(FZRGB(FZPalette.quietFill, scheme: .light, contrast: .standard))
        let quietDark = try XCTUnwrap(FZRGB(FZPalette.quietFill, scheme: .dark, contrast: .standard))
        XCTAssertGreaterThanOrEqual(quietLight.contrastRatio(with: FZRGB(red: 0, green: 0, blue: 0)), 7)
        XCTAssertGreaterThanOrEqual(quietDark.contrastRatio(with: .white), 7)
        #endif
    }

    #if canImport(UIKit)
    /// `color` resolved for `traits` and laid over `background` as the screen
    /// blends it, channel by channel by its opacity; opaque without one.
    private func drawn(_ color: UIColor, over background: FZRGB?, _ traits: UITraitCollection) -> FZRGB? {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        guard let background else { return FZRGB(red: red, green: green, blue: blue) }
        func blend(_ top: CGFloat, _ bottom: Double) -> Double { Double(top * alpha) + bottom * Double(1 - alpha) }
        return FZRGB(red: blend(red, background.red), green: blend(green, background.green), blue: blend(blue, background.blue))
    }
    #endif

    /// Within one 8-bit step on every channel: resolving a colour rounds it.
    private func isClose(_ first: FZRGB, _ second: FZRGB) -> Bool {
        [abs(first.red - second.red), abs(first.green - second.green), abs(first.blue - second.blue)]
            .allSatisfy { $0 <= 1.0 / 255 }
    }
}
