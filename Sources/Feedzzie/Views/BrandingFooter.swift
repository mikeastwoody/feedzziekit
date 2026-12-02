import SwiftUI

/// "Powered by Feedzzie" with the Feedzzie sign before it — the white-label /
/// monetization hook — at the foot of a screen's content: the last row of the
/// board's list, the end of the roadmap and of a board's loading or empty
/// state, and the end of the new-idea sheet's form. Nothing is pinned on
/// screen: it scrolls with the content, and the board's list ends with room
/// for the floating "+", so the "+" never covers it. A screen may place it
/// anywhere else the same way.
///
/// It renders only when ``FeedzzieConfig/showBranding`` is `true`, so callers can
/// embed it unconditionally and it self-hides to nothing when branding is off.
/// Paid organizations set `show_branding: false` server-side (or
/// `Feedzzie.config.showBranding = false`) to remove it.
///
/// It is the Feedzzie sign, a speech bubble with a vote arrow in indigo
/// (`#6366F1`, the same in light and dark; a vector image in the package's
/// asset catalog), then `feedzzie.branding.poweredBy`: its wording in the
/// secondary ink, which reaches 4.5:1 on every background it is drawn on
/// (``FZPalette/secondaryInk``) and "Feedzzie" in bold in the primary ink,
/// where each language's wording puts it. The brand name stays literal in
/// every locale; only the surrounding wording is localized.
///
/// The whole of it is one button that opens `https://feedzzie.com`, at least
/// 44 pt tall. It fills the width it is offered (all of it opens the link);
/// `.fixedSize()` keeps it to its own width. VoiceOver reads the string as one
/// link (identifier `feedzzie.branding`), and the sign is hidden from it.
///
/// The sign and the gap before the text grow with the text and keep their
/// proportions to it (15 pt and 6 pt beside the default 12 pt caption). A sign
/// drawn up to 24 pt has the mark's thicker arrow, so the arrow does not get
/// lost; larger, its regular one. When the text does not fit on one line
/// beside the sign (at the accessibility sizes), the sign goes above it and
/// the text wraps, centred.
@available(iOS 16, macOS 13, *)
struct FeedzzieBrandingFooter: View {
    @Environment(\.openURL) private var openURL

    /// The sign's side: 15 pt beside the default caption, growing with it.
    @ScaledMetric(relativeTo: .caption) private var signSide: CGFloat = 15
    /// Between the sign and the text: 6 pt beside the default caption.
    @ScaledMetric(relativeTo: .caption) private var signSpacing: CGFloat = 6

    static let url = URL(string: "https://feedzzie.com")!

    /// The brand name, literal in every language's wording.
    static let brand = "Feedzzie"

    /// The least height: the smallest comfortable touch target.
    static let minimumHeight: CGFloat = 44

    private var theme: FeedzzieTheme { Feedzzie.theme }

    /// The drawing of the sign at `side` points, from the package's asset
    /// catalog: up to 24 pt the one with the thicker arrow, larger the mark's
    /// regular one.
    static func signImageName(side: CGFloat) -> String {
        side <= 24 ? "FeedzzieSignSmall" : "FeedzzieSign"
    }

    /// `text` with ``brand`` in bold in the primary ink and the rest in the
    /// secondary ink (``FZPalette/secondaryInk``, 4.5:1 or more on every
    /// background the footer is drawn on). The characters are `text`'s, so it
    /// reads as the string.
    static func styled(_ text: String) -> AttributedString {
        var styled = AttributedString(text)
        styled.foregroundColor = FZPalette.secondaryInk
        if let range = styled.range(of: brand) {
            styled[range].foregroundColor = Color.primary
            styled[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return styled
    }

    var body: some View {
        if Feedzzie.config.showBranding {
            link
        }
    }

    private var link: some View {
        let wording = FZStrings.string("feedzzie.branding.poweredBy")
        return Button {
            openURL(Self.url)
        } label: {
            // The sign beside the text while the text fits on one line there;
            // otherwise the sign above the text, which wraps.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: signSpacing) {
                    sign
                    text(wording)
                        .fixedSize()
                }
                VStack(spacing: signSpacing) {
                    sign
                    text(wording)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, theme.spacing(8))
            .frame(maxWidth: .infinity, minHeight: Self.minimumHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(wording))
        .accessibilityAddTraits(.isLink)
        .accessibilityIdentifier("feedzzie.branding")
    }

    private var sign: some View {
        Image(decorative: Self.signImageName(side: signSide), bundle: .module)
            .renderingMode(.original)
            .resizable()
            .frame(width: signSide, height: signSide)
            .accessibilityHidden(true)
    }

    private func text(_ wording: String) -> some View {
        Text(Self.styled(wording))
            .font(.caption)
            .multilineTextAlignment(.center)
    }
}

@available(iOS 16, macOS 13, *)
#Preview("Branding footer") {
    VStack(spacing: 24) {
        FeedzzieBrandingFooter()
            .fixedSize()
        FeedzzieBrandingFooter()
            .environment(\.dynamicTypeSize, .accessibility5)
    }
}
