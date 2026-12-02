import SwiftUI

/// The system's prominent button with white text on the accent lowered until
/// white reads on it (``FZFilledInk``): the board's "Try again" when it could
/// not load its ideas.
@available(iOS 16, macOS 13, *)
struct FZFilledButton: View {
    let title: String
    /// An SF Symbol before the title, or `nil` for the title alone.
    var systemImage: String?
    /// The board's accent, lowered under white.
    let tint: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .multilineTextAlignment(.center)
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(FZFilledInk.ink)
        }
        .buttonStyle(.borderedProminent)
        #if os(iOS)
        .buttonBorderShape(.capsule)
        #endif
        .tint(FZFilledInk.fill(tint, scheme: colorScheme, contrast: colorSchemeContrast))
    }
}
