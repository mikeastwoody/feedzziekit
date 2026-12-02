import SwiftUI

/// Whether the running OS draws the system's Liquid Glass bars and buttons
/// (iOS 26 / macOS 26 and later, built with a toolchain that has them).
/// ``FZToolbarRoleButton`` and the board's chrome (``FZNewIdeaButton``, the
/// fixed band of tabs and their glass, the title's subtitle) take it as a
/// parameter with this default, so tests can walk both branches on any OS.
enum FZAdaptive {
    @MainActor
    static var isModernOS: Bool {
        if Feedzzie.forcesLegacyDesign { return false }
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, *) { return true }
        #endif
        return false
    }
}

extension Feedzzie {
    /// Takes the pre-iOS 26 branch of ``FZAdaptive`` on a newer system, for
    /// the demo app's screenshots of the fallback. Not public API: reach it
    /// with `@_spi(Testing) import Feedzzie`, and set it before the first
    /// view is drawn.
    @_spi(Testing) public static var forcesLegacyDesign = false
}

/// A sheet's bar button that says what it does in words — "Cancel" and
/// "Submit" on the new-idea sheet, "Done" on a board presented modally — on
/// every iOS version, instead of the iOS 26 ✓ and ✕ glyphs.
///
/// From iOS 26 the enabled "Submit" given a `fill` is drawn in white on a
/// prominent fill of that tint, lowered until white reads on it
/// (``FZFilledInk``); disabled, or with no `fill`, it is the bar's own text
/// button. "Cancel" and "Done" are the bar's own text buttons, which iOS 26
/// draws in its glass, in the primary ink: the accent as their text measured
/// 3.5:1 on the dark glass, and the bar stays monochrome.
@available(iOS 16, macOS 13, *)
struct FZToolbarRoleButton: View {
    enum Role {
        /// Sends what was written ("Submit").
        case confirm
        /// Discards what was being edited ("Cancel").
        case cancel
        /// Closes something that is not being edited ("Done").
        case close
    }

    let role: Role
    let title: String
    /// The accent under the iOS 26 "Submit", before it is lowered; `nil`
    /// keeps the bar's own text button.
    let fill: Color?
    /// See ``FZAdaptive``: tests pin it to walk the pre-iOS 26 branch.
    let isModernOS: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.isEnabled) private var isEnabled

    init(
        _ role: Role,
        title: String,
        fill: Color? = nil,
        isModernOS: Bool = FZAdaptive.isModernOS,
        action: @escaping () -> Void
    ) {
        self.role = role
        self.title = title
        self.fill = fill
        self.isModernOS = isModernOS
        self.action = action
    }

    var body: some View {
        #if compiler(>=6.2)
        if isModernOS, #available(iOS 26, macOS 26, *), role == .confirm, fill != nil, isEnabled {
            prominentButton
        } else {
            textButton
        }
        #else
        textButton
        #endif
    }

    /// The tint under the iOS 26 "Submit": ``fill`` lowered until white reads
    /// on it, or `nil` to keep the inherited tint.
    var prominentTint: Color? {
        fill.map { FZFilledInk.fill($0, scheme: colorScheme, contrast: colorSchemeContrast) }
    }

    @ViewBuilder
    private var textButton: some View {
        if role == .confirm {
            Button(title, role: textRole, action: action)
        } else {
            Button(title, role: textRole, action: action)
                .tint(.primary)
        }
    }

    #if compiler(>=6.2)
    /// The system's own ink on a prominent bar button is not white (iOS 27
    /// draws it light cyan, under 4.5:1 on the lowered fill), and a
    /// `foregroundStyle` from outside a bar button is lost when SwiftUI
    /// bridges it to UIKit, so the title carries its own white.
    @available(iOS 26, macOS 26, *)
    private var prominentButton: some View {
        Button(action: action) {
            Text(title)
                .fontWeight(.semibold)
                .foregroundStyle(FZFilledInk.ink)
        }
        .tint(prominentTint)
        .buttonStyle(.glassProminent)
    }
    #endif

    /// Cancelling and closing carry the cancel role; confirming carries none.
    private var textRole: ButtonRole? {
        switch role {
        case .confirm: return nil
        case .cancel, .close: return .cancel
        }
    }
}
