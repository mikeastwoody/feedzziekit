import SwiftUI

/// Line limits that give way at the accessibility text sizes.
///
/// Rows and cards clamp an idea's title and description to a couple of lines
/// so the board stays scannable. At the accessibility sizes (AX1–AX5) a line
/// holds only a few words, so the same clamp hides most of the text behind an
/// ellipsis ("Export the st…"); there the limit is lifted and the text wraps in
/// full.
enum FZLineLimit {
    /// `limit` below the accessibility sizes; no limit (`nil`) at them.
    static func lineLimit(_ limit: Int, at size: DynamicTypeSize) -> Int? {
        size.isAccessibilitySize ? nil : limit
    }
}

extension View {
    /// `lineLimit(limit)`, lifted at the accessibility text sizes (see
    /// ``FZLineLimit``): the user's, even where ``View/feedzzieWholeWords(_:)``
    /// draws the text at a smaller size.
    func feedzzieLineLimit(_ limit: Int) -> some View {
        modifier(AccessibilityLineLimit(limit: limit))
    }
}

private struct UserTextSizeKey: EnvironmentKey {
    static let defaultValue: DynamicTypeSize? = nil
}

extension EnvironmentValues {
    /// The user's text size, set by ``View/feedzzieWholeWords(_:)`` where it
    /// draws its view at a smaller one, so the line limits follow the user's.
    var feedzzieUserTextSize: DynamicTypeSize? {
        get { self[UserTextSizeKey.self] }
        set { self[UserTextSizeKey.self] = newValue }
    }
}

private struct AccessibilityLineLimit: ViewModifier {
    let limit: Int
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.feedzzieUserTextSize) private var userTextSize

    func body(content: Content) -> some View {
        content.lineLimit(FZLineLimit.lineLimit(limit, at: userTextSize ?? dynamicTypeSize))
    }
}
