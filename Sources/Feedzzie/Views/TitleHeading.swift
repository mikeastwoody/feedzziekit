import SwiftUI
#if os(iOS)
import UIKit
#endif

/// A screen's title as a heading that wraps, shown on iOS where the navigation
/// bar's large title would be cut.
///
/// The large title takes one line and ends in an ellipsis when it does not fit:
/// at the accessibility text sizes after a word or two ("Suggestion…"), and at
/// any size when the title is wider than the bar ("Vorschläge und Road…").
/// There ``View/feedzzieNavigationTitle(_:)`` leaves the bar without a title
/// and the screen puts this heading at the top of its content instead — the
/// first row of a list, or above a loading / empty state. Elsewhere it renders
/// nothing and the bar keeps its large title.
@available(iOS 16, macOS 13, *)
struct FZTitleHeading: View {
    let title: String
    @Environment(\.feedzzieShowsTitleHeading) private var isShown

    /// The room the bar keeps on each side of its large title, taken at the
    /// widest system margin (20 pt, on the largest iPhones) so a title is never
    /// measured against more room than it gets.
    static let largeTitleMargin: CGFloat = 20

    /// Whether the heading replaces the bar's title of a screen `width` points
    /// wide (`nil` before it is measured) at `size` and `legibilityWeight`
    /// (Bold Text), on iOS: at the accessibility sizes, or when `title` does
    /// not fit on the large title's line. macOS has no large titles to cut.
    static func isShown(
        title: String,
        at size: DynamicTypeSize,
        width: CGFloat?,
        design: Font.Design = .default,
        legibilityWeight: LegibilityWeight? = nil
    ) -> Bool {
        #if os(iOS)
        if size.isAccessibilitySize { return true }
        guard let width else { return false }
        let titleWidth = largeTitleWidth(of: title, at: size, design: design, legibilityWeight: legibilityWeight)
        return titleWidth > width - 2 * largeTitleMargin
        #else
        return false
        #endif
    }

    var body: some View {
        if isShown {
            Text(title)
                .font(.largeTitle.bold())
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("feedzzie.titleHeading")
        }
    }
}

#if os(iOS)
@available(iOS 16, *)
extension FZTitleHeading {
    /// The width `title` takes on one line as the navigation bar's large title
    /// at `size` and `legibilityWeight`: the system's bold large-title font,
    /// which Bold Text draws at the heaviest weight (black), measured in the
    /// theme's font `design` too when it has one, keeping whichever is wider.
    static func largeTitleWidth(
        of title: String,
        at size: DynamicTypeSize,
        design: Font.Design = .default,
        legibilityWeight: LegibilityWeight? = nil
    ) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        let regular = UIFont.preferredFont(forTextStyle: .largeTitle, compatibleWith: traits).fontDescriptor
        let weight: UIFont.Weight = legibilityWeight == .bold ? .black : .bold
        let bold = regular.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        var fonts = [bold]
        if design != .default, let designed = bold.withDesign(systemDesign(design)) {
            fonts.append(designed)
        }
        return fonts
            .map { (title as NSString).size(withAttributes: [.font: UIFont(descriptor: $0, size: 0)]).width }
            .max() ?? 0
    }

    private static func systemDesign(_ design: Font.Design) -> UIFontDescriptor.SystemDesign {
        switch design {
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        default: return .default
        }
    }
}
#endif

/// A board's full-screen state (loading, empty): the title heading above it
/// when the bar's title would be cut, and the branding footer below it, each in
/// its own space so neither covers the state.
///
/// They scroll together and fill at least the screen: the state stays
/// centred, and when large text makes them taller than the screen they scroll
/// instead of the state's text being cut.
@available(iOS 16, macOS 13, *)
struct FZBoardStateScreen<Content: View>: View {
    let title: String
    var showsBranding = true
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    FZTitleHeading(title: title)
                        .padding(.horizontal, 16)
                    content
                    if showsBranding {
                        FeedzzieBrandingFooter()
                    }
                }
                .frame(minHeight: proxy.size.height)
            }
        }
    }
}

private struct ShowsTitleHeadingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the screen shows ``FZTitleHeading`` instead of the bar's title,
    /// set by ``View/feedzzieNavigationTitle(_:)`` for the screen's content.
    var feedzzieShowsTitleHeading: Bool {
        get { self[ShowsTitleHeadingKey.self] }
        set { self[ShowsTitleHeadingKey.self] = newValue }
    }
}

extension View {
    /// `navigationTitle(title)`, except that on iOS, where the bar's large
    /// title would be cut (at the accessibility text sizes, or a title wider
    /// than the screen), the bar shows no title and the screen shows
    /// ``FZTitleHeading`` instead. The title still names the screen for the
    /// back button of a pushed screen.
    func feedzzieNavigationTitle(_ title: String) -> some View {
        modifier(NavigationTitleOrHeading(title: title))
    }
}

@available(iOS 16, macOS 13, *)
private struct NavigationTitleOrHeading: ViewModifier {
    let title: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight
    // The screen's width, the large title's line plus the bar's margins.
    @State private var width: CGFloat?

    private var showsHeading: Bool {
        FZTitleHeading.isShown(
            title: title,
            at: dynamicTypeSize,
            width: width,
            design: Feedzzie.theme.fontDesign,
            legibilityWeight: legibilityWeight
        )
    }

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .environment(\.feedzzieShowsTitleHeading, showsHeading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(showsHeading ? .inline : .automatic)
            .toolbar {
                if showsHeading {
                    // An empty title view: the inline title would be cut too.
                    ToolbarItem(placement: .principal) {
                        Color.clear
                            .frame(width: 1, height: 1)
                            .accessibilityHidden(true)
                    }
                }
            }
        #else
        content.navigationTitle(title)
        #endif
    }
}
