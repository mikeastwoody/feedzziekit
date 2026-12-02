import SwiftUI
#if canImport(MessageUI) && os(iOS)
import MessageUI
#endif
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The mail the "Report" action on an idea writes: to the app's support
/// address (``FeedzzieConfig/supportEmail``), with the idea's title and
/// identifier and the app's name, in the user's language. Reporting also hides
/// the idea on this device.
struct FZIdeaReport {
    let recipient: String
    let ideaID: String
    let subject: String
    let body: String

    /// The report about `idea`, or `nil` when the app set no support address:
    /// then the action does not show.
    @MainActor
    init?(idea: Idea, config: FeedzzieConfig = Feedzzie.config, appName: String = FZIdeaReport.appName) {
        guard let recipient = config.resolvedSupportEmail else { return nil }
        self.recipient = recipient
        ideaID = idea.id
        subject = FZStrings.format("feedzzie.report.subject", idea.title, appName)
        body = FZStrings.format("feedzzie.report.body", appName, idea.title, idea.id)
    }

    /// The host app's name as the Home Screen shows it.
    static var appName: String {
        let info = Bundle.main.infoDictionary
        return info?["CFBundleDisplayName"] as? String ?? info?["CFBundleName"] as? String ?? ""
    }

    /// The mail as a `mailto:` link, which the user's mail app opens filled
    /// in. The subject and body are percent-encoded whole, so an `&`, `=` or
    /// `+` in an idea's title stays part of it.
    var mailtoURL: URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        guard let to = recipient.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let subject = subject.addingPercentEncoding(withAllowedCharacters: allowed),
              let body = body.addingPercentEncoding(withAllowedCharacters: allowed)
        else { return nil }
        return URL(string: "mailto:\(to)?subject=\(subject)&body=\(body)")
    }

    /// The message of the alert that stands in for the mail: where to write
    /// and the idea's identifier to include.
    var noMailMessage: String {
        FZStrings.format("feedzzie.report.noMail.message", recipient, ideaID)
    }

    /// Opens the mail's ``mailtoURL`` in the user's mail app. `sent` runs once
    /// an app takes it, and `unsent` when none does, so the user can still be
    /// told where to write.
    @MainActor
    func send(openURL: OpenURLAction, sent: @escaping () -> Void = {}, unsent: @escaping () -> Void) {
        guard let mailtoURL else { return unsent() }
        openURL(mailtoURL) { accepted in
            if accepted { sent() } else { unsent() }
        }
    }

    /// Reports `idea`: hides it on this device at once, then opens the mail
    /// when the device can send mail from the Mail app (`canSendMail`), or
    /// calls `showAddress` when it cannot.
    ///
    /// Whether a `mailto:` link opened does not decide it: with the Mail app
    /// installed and no account in it, the system takes the link and opens
    /// Mail's account setup, so the report would never be written.
    @MainActor
    func file(
        about idea: Idea,
        moderation: BoardModerationStore,
        canSendMail: Bool,
        openURL: OpenURLAction,
        sent: @escaping () -> Void,
        showAddress: @escaping () -> Void
    ) {
        moderation.hide(idea)
        guard canSendMail else { return showAddress() }
        send(openURL: openURL, sent: sent, unsent: showAddress)
    }
}

/// The device's mail and clipboard, as "Report" uses them.
enum FZMail {
    /// Whether the device can send mail from the Mail app: one of its accounts
    /// is set up there. Always `false` on macOS, where the SDK cannot tell.
    @MainActor
    static var canSendMail: Bool {
        #if canImport(MessageUI) && os(iOS)
        return MFMailComposeViewController.canSendMail()
        #else
        return false
        #endif
    }

    /// Puts `text` on the clipboard.
    @MainActor
    static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
