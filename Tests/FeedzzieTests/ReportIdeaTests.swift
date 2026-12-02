import SwiftUI
import XCTest
@testable import Feedzzie

/// FeedzzieKit 0.1.3: each idea has a discreet "Report" that opens a mail to
/// the app's support address about that idea (Apple's guideline 1.2). It shows
/// only when the app set ``FeedzzieConfig/supportEmail``, and the mail carries
/// the idea's identifier.
///
/// FeedzzieKit 0.1.4: reporting hides the idea on this device at once, and a
/// device that cannot send mail from the Mail app gets an alert with the
/// address and the idea's identifier instead, whatever a `mailto:` link would
/// answer.
final class ReportIdeaTests: XCTestCase {

    override func tearDown() {
        MainActor.assumeIsolated { Feedzzie.config = FeedzzieConfig() }
        super.tearDown()
    }

    private let idea = Idea(
        id: "6f1c2b9e-4d1a-4c55-9a43-2f0e7b1d8c11",
        title: "Export & share + sync #1?",
        description: "As a spreadsheet.",
        status: .open,
        voteCount: 3,
        commentCount: 0,
        createdAt: .now
    )

    // MARK: - Only with an address

    @MainActor
    func testThereIsNoSupportAddressByDefault() {
        XCTAssertNil(FeedzzieConfig().supportEmail)
        XCTAssertNil(FZIdeaReport(idea: idea, config: FeedzzieConfig(), appName: "Hazlo"))
    }

    @MainActor
    func testABlankSupportAddressLeavesTheReportOut() {
        for blank in ["", "   ", "\n\t"] {
            XCTAssertNil(FZIdeaReport(idea: idea, config: FeedzzieConfig(supportEmail: blank), appName: "Hazlo"), "\"\(blank)\"")
        }
    }

    @MainActor
    func testASupportAddressWritesTheReportToIt() throws {
        let report = try XCTUnwrap(FZIdeaReport(idea: idea, config: FeedzzieConfig(supportEmail: " soporte@hazlo.app\n"), appName: "Hazlo"))
        XCTAssertEqual(report.recipient, "soporte@hazlo.app")
    }

    /// The detail bar's "…" menu offers "Report" only with an address.
    @MainActor
    func testTheDetailsReportShowsOnlyWithASupportAddress() {
        let store = BoardModerationStore(defaults: nil)
        XCTAssertFalse(FZIdeaActionsMenu.actions(for: idea, config: FeedzzieConfig(), moderation: store).contains(.report),
                       "no address: no Report")
        let withAddress = FeedzzieConfig(supportEmail: "soporte@hazlo.app")
        XCTAssertTrue(FZIdeaActionsMenu.actions(for: idea, config: withAddress, moderation: store).contains(.report),
                      "with an address: Report")
    }

    /// The detail's header is an accessibility container: its identifier
    /// (`feedzzie.detail.header`) names the header instead of replacing the
    /// ones of the vote (`feedzzie.detail.vote`) and of the subscribe button,
    /// so UI tests find them. The idea's status, title, description and
    /// comment count still read as one element.
    @MainActor
    func testTheDetailsHeaderContainsTheVoteWithoutRenamingIt() {
        let header = Feedzzie.IdeaDetailView(idea: idea).ideaHeader

        XCTAssertEqual(reflectedValues(of: AccessibilityChildBehavior.self, in: header), [.combine, .contain])
    }

    // MARK: - The mail

    @MainActor
    func testTheMailCarriesTheIdeasTitleAndIdentifierAndTheAppsName() throws {
        let report = try XCTUnwrap(FZIdeaReport(idea: idea, config: FeedzzieConfig(supportEmail: "soporte@hazlo.app"), appName: "Hazlo"))
        XCTAssertTrue(report.subject.contains(idea.title), report.subject)
        XCTAssertTrue(report.subject.contains("Hazlo"), report.subject)
        XCTAssertTrue(report.body.contains(idea.id), report.body)
        XCTAssertTrue(report.body.contains(idea.title), report.body)
        XCTAssertTrue(report.body.contains("Hazlo"), report.body)
    }

    /// The `mailto:` link carries the same mail, whole: the `&`, `+`, `#` and
    /// `?` of the title stay in the subject instead of splitting the link.
    @MainActor
    func testTheMailtoLinkCarriesTheSameMail() throws {
        let report = try XCTUnwrap(FZIdeaReport(idea: idea, config: FeedzzieConfig(supportEmail: "soporte@hazlo.app"), appName: "Hazlo"))
        let url = try XCTUnwrap(report.mailtoURL)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "mailto")
        XCTAssertEqual(components.path, "soporte@hazlo.app")
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
        XCTAssertEqual(items.count, 2, url.absoluteString)
        XCTAssertEqual(items["subject"], report.subject)
        XCTAssertEqual(items["body"], report.body)
        XCTAssertTrue(url.absoluteString.contains(idea.id), url.absoluteString)
    }

    // MARK: - Sending

    /// Sending opens the report's `mailto:` link; a mail app that takes it
    /// leaves nothing more to show.
    @MainActor
    func testSendingOpensTheMailtoLink() async throws {
        let report = try XCTUnwrap(FZIdeaReport(idea: idea, config: FeedzzieConfig(supportEmail: "soporte@hazlo.app"), appName: "Hazlo"))
        let unsent = expectation(description: "no alert")
        unsent.isInverted = true
        var opened: URL?
        report.send(openURL: OpenURLAction { url in
            opened = url
            return .handled
        }) {
            unsent.fulfill()
        }
        await fulfillment(of: [unsent], timeout: 0.5)
        XCTAssertEqual(opened, report.mailtoURL)
    }

    /// With no mail app to take the link, the report is left unsent, so the
    /// button can give the support address instead of doing nothing.
    @MainActor
    func testALinkNoMailAppTakesLeavesTheReportUnsent() async throws {
        let report = try XCTUnwrap(FZIdeaReport(idea: idea, config: FeedzzieConfig(supportEmail: "soporte@hazlo.app"), appName: "Hazlo"))
        let unsent = expectation(description: "the address is shown")
        report.send(openURL: OpenURLAction { _ in .discarded }) {
            unsent.fulfill()
        }
        await fulfillment(of: [unsent], timeout: 1)
    }

    // MARK: - Hidden at once, and without mail (0.1.4)

    /// Reporting hides the idea before anything else happens: without mail,
    /// the alert shows at once and no link is opened, even one that would
    /// open (a Mail app with no account takes `mailto:` and never sends it).
    @MainActor
    func testWithoutMailReportingHidesTheIdeaAndShowsTheAddressAtOnce() throws {
        let report = try XCTUnwrap(FZIdeaReport(idea: idea, config: FeedzzieConfig(supportEmail: "soporte@hazlo.app"), appName: "Hazlo"))
        let store = BoardModerationStore(defaults: nil)
        var shown = false
        var sent = false

        report.file(
            about: idea,
            moderation: store,
            canSendMail: false,
            openURL: OpenURLAction { _ in
                XCTFail("no link without mail")
                return .handled
            },
            sent: { sent = true },
            showAddress: { shown = true }
        )

        XCTAssertTrue(shown, "the address shows at once")
        XCTAssertFalse(sent)
        XCTAssertEqual(store.hiddenIdeaIDs, [idea.id])
        XCTAssertFalse(store.isVisible(idea))
        XCTAssertEqual(store.visible([idea]), [])
    }

    /// With mail, the report opens the `mailto:` link, as in 0.1.3, and the
    /// idea is hidden all the same.
    @MainActor
    func testWithMailReportingHidesTheIdeaAndOpensTheMail() async throws {
        let report = try XCTUnwrap(FZIdeaReport(idea: idea, config: FeedzzieConfig(supportEmail: "soporte@hazlo.app"), appName: "Hazlo"))
        let store = BoardModerationStore(defaults: nil)
        let sent = expectation(description: "the mail opens")
        var opened: URL?

        report.file(
            about: idea,
            moderation: store,
            canSendMail: true,
            openURL: OpenURLAction { url in
                opened = url
                return .handled
            },
            sent: { sent.fulfill() },
            showAddress: { XCTFail("the mail opened: no alert") }
        )

        XCTAssertFalse(store.isVisible(idea), "hidden before the mail opens")
        await fulfillment(of: [sent], timeout: 1)
        XCTAssertEqual(opened, report.mailtoURL)
    }

    /// With mail, a link no app takes still ends in the alert.
    @MainActor
    func testWithMailALinkNoAppTakesShowsTheAddress() async throws {
        let report = try XCTUnwrap(FZIdeaReport(idea: idea, config: FeedzzieConfig(supportEmail: "soporte@hazlo.app"), appName: "Hazlo"))
        let store = BoardModerationStore(defaults: nil)
        let shown = expectation(description: "the address is shown")

        report.file(
            about: idea,
            moderation: store,
            canSendMail: true,
            openURL: OpenURLAction { _ in .discarded },
            sent: { XCTFail("no app took the mail") },
            showAddress: { shown.fulfill() }
        )

        await fulfillment(of: [shown], timeout: 1)
        XCTAssertFalse(store.isVisible(idea))
    }

    /// The alert names the support address and the idea's identifier.
    @MainActor
    func testTheNoMailAlertGivesTheAddressAndTheIdeasIdentifier() throws {
        let report = try XCTUnwrap(FZIdeaReport(idea: idea, config: FeedzzieConfig(supportEmail: "soporte@hazlo.app"), appName: "Hazlo"))
        XCTAssertTrue(report.noMailMessage.contains("soporte@hazlo.app"), report.noMailMessage)
        XCTAssertTrue(report.noMailMessage.contains(idea.id), report.noMailMessage)
    }

    #if os(macOS)
    /// On macOS the SDK cannot tell whether mail is set up, so the alert
    /// always gives the address.
    @MainActor
    func testMacOSAlwaysGivesTheAddress() {
        XCTAssertFalse(FZMail.canSendMail)
    }
    #endif

    /// A reported idea stays hidden on this device until "Show hidden ideas".
    @MainActor
    func testAReportedIdeaStaysHiddenOnTheDevice() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: temporarySuiteName()))

        BoardModerationStore(defaults: defaults).hide(idea)
        let reopened = BoardModerationStore(defaults: defaults)
        XCTAssertFalse(reopened.isVisible(idea))
        XCTAssertEqual(defaults.stringArray(forKey: "com.feedzzie.sdk.hiddenIdeaIDs"), [idea.id], "in the SDK's own key")

        reopened.showHiddenIdeas()
        XCTAssertTrue(reopened.isVisible(idea))
        XCTAssertTrue(BoardModerationStore(defaults: defaults).isVisible(idea))
    }
}
