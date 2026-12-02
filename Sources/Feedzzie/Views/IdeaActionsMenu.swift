import SwiftUI

/// The "…" menu in an idea detail's bar: "Report" when the app set
/// ``FeedzzieConfig/supportEmail``, and "Block author" when the server sent who
/// wrote the idea (``Idea/authorRef``) and this device did not send it. With
/// neither, the bar shows no menu.
///
/// "Report" hides the idea on this device, then opens the report in the
/// user's mail app and closes the detail; when the device cannot send mail, an
/// alert gives the address and the idea's identifier first. "Block author"
/// asks first; after the user confirms, every idea of that author stops
/// showing on this device and the detail closes.
@available(iOS 16, macOS 13, *)
struct FZIdeaActionsMenu: ViewModifier {
    /// What the menu offers.
    enum Action: Equatable {
        case report
        case block
    }

    let idea: Idea
    @ObservedObject private var moderation: BoardModerationStore
    private let canSendMail: @MainActor () -> Bool
    /// Blocks the idea's author, once the user confirms.
    private let blockAuthor: @MainActor () -> Void
    /// Closes the idea's detail once it is reported or its author blocked.
    private let close: () -> Void

    @Environment(\.openURL) private var openURL
    // The report shown with its address in an alert, instead of a mail.
    @State private var unsentReport: FZIdeaReport?
    @State private var isConfirmingBlock = false

    init(
        idea: Idea,
        moderation: BoardModerationStore = .shared,
        canSendMail: @escaping @MainActor () -> Bool = { FZMail.canSendMail },
        blockAuthor: @escaping @MainActor () -> Void,
        close: @escaping () -> Void
    ) {
        self.idea = idea
        self.moderation = moderation
        self.canSendMail = canSendMail
        self.blockAuthor = blockAuthor
        self.close = close
    }

    /// What the menu offers for `idea`, in its order: "Report" with a support
    /// address, "Block author" when the idea offers it.
    @MainActor
    static func actions(for idea: Idea, config: FeedzzieConfig, moderation: BoardModerationStore) -> [Action] {
        var actions: [Action] = []
        if FZIdeaReport(idea: idea, config: config) != nil { actions.append(.report) }
        if moderation.canBlockAuthor(of: idea) { actions.append(.block) }
        return actions
    }

    private var actions: [Action] {
        Self.actions(for: idea, config: Feedzzie.config, moderation: moderation)
    }

    func body(content: Content) -> some View {
        content
            .toolbar { menuItem }
            .alert(
                FZStrings.string("feedzzie.report.action"),
                isPresented: unsentBinding,
                presenting: unsentReport
            ) { report in
                Button(FZStrings.string("feedzzie.report.noMail.copy")) {
                    FZMail.copy(report.recipient)
                    finish()
                }
                if let mailtoURL = report.mailtoURL {
                    Button(FZStrings.string("feedzzie.report.noMail.open")) {
                        openURL(mailtoURL)
                        finish()
                    }
                }
                Button(FZStrings.string("feedzzie.action.ok"), role: .cancel) {
                    finish()
                }
            } message: { report in
                Text(report.noMailMessage)
            }
            .feedzzieBlockAuthorAlert(isPresented: $isConfirmingBlock) {
                blockAuthor()
                fzAfterAlert { close() }
            }
    }

    @ToolbarContentBuilder
    private var menuItem: some ToolbarContent {
        if !actions.isEmpty {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if actions.contains(.report) {
                        Button {
                            report()
                        } label: {
                            Label(FZStrings.string("feedzzie.report.action"), systemImage: "flag")
                        }
                        .accessibilityIdentifier("feedzzie.detail.report")
                    }
                    if actions.contains(.block) {
                        Button(role: .destructive) {
                            isConfirmingBlock = true
                        } label: {
                            Label(FZStrings.string("feedzzie.block.action"), systemImage: "hand.raised")
                        }
                        .accessibilityIdentifier("feedzzie.detail.block")
                    }
                } label: {
                    Label(FZStrings.string("feedzzie.detail.moreActions"), systemImage: "ellipsis")
                }
                .accessibilityIdentifier("feedzzie.detail.moreActions")
            }
        }
    }

    /// Files the report: hides the idea, then sends the mail or shows the
    /// address.
    private func report() {
        guard let report = FZIdeaReport(idea: idea) else { return }
        report.file(
            about: idea,
            moderation: moderation,
            canSendMail: canSendMail(),
            openURL: openURL,
            sent: { close() },
            showAddress: { unsentReport = report }
        )
    }

    /// Closes the alert and then the detail of the idea, which is now hidden.
    private func finish() {
        unsentReport = nil
        fzAfterAlert { close() }
    }

    private var unsentBinding: Binding<Bool> {
        Binding(
            get: { unsentReport != nil },
            set: { if !$0 { unsentReport = nil } }
        )
    }
}
