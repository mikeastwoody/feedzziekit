import SwiftUI

/// Runs `action` once the alert that is closing has gone, so an alert's action
/// closes the detail after the alert rather than while it is still on screen.
@MainActor
func fzAfterAlert(_ action: @escaping @MainActor () -> Void) {
    Task { @MainActor in
        try? await Task.sleep(nanoseconds: 450_000_000)
        action()
    }
}

extension View {
    /// The confirmation before blocking whoever sent an idea: "Block"
    /// (destructive) runs `block`; "Cancel" leaves everything as it was.
    func feedzzieBlockAuthorAlert(isPresented: Binding<Bool>, block: @escaping () -> Void) -> some View {
        alert(FZStrings.string("feedzzie.block.confirm.title"), isPresented: isPresented) {
            Button(FZStrings.string("feedzzie.block.confirm.button"), role: .destructive, action: block)
            Button(FZStrings.string("feedzzie.action.cancel"), role: .cancel) {}
        } message: {
            Text(FZStrings.string("feedzzie.block.confirm.message"))
        }
    }
}

/// "Block author" in an idea row's context menu, when the idea offers it
/// (``BoardModerationStore/canBlockAuthor(of:)``). Without it the row has no
/// context menu, as before.
@available(iOS 16, macOS 13, *)
struct FZBlockAuthorMenu: ViewModifier {
    let canBlock: Bool
    let block: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if canBlock {
            content.contextMenu {
                Button(role: .destructive, action: block) {
                    Label(FZStrings.string("feedzzie.block.action"), systemImage: "hand.raised")
                }
                .accessibilityIdentifier("feedzzie.list.row.block")
            }
        } else {
            content
        }
    }
}
