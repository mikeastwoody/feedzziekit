import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The board's own colours: the fill of a vote not cast and each status
/// label's ink and fill (the status tabs sit on glass since 0.2.2). Every
/// ink reaches 4.5:1 on its fill in light and in dark
/// (`StatusTabsTests.testEveryLabelReadsOnItsFill`); the accent is not one of
/// them, so a host's theme never makes a label unreadable.
enum FZPalette {
    /// Under the primary ink of a vote not cast.
    ///
    /// On iOS it is the system's translucent fill, so it stands out from
    /// whatever lies under it, a sheet's raised background in dark included
    /// (an opaque #1C1C1E there was that background's own colour):
    /// `secondarySystemFill` in light, #E9E9EB on white, and
    /// `tertiarySystemFill` in dark, #1C1C1F on black and #323235 on a sheet's
    /// #1C1C1E. The primary ink reaches 7:1 on it on each
    /// (`StatusTabsTests.testTheQuietFillShowsOnTheScreenAndOnASheet`).
    static let quietFill: Color = {
        #if canImport(UIKit)
        return Color(uiColor: UIColor { @Sendable traits in
            let fill: UIColor = traits.userInterfaceStyle == .dark ? .tertiarySystemFill : .secondarySystemFill
            return fill.resolvedColor(with: traits)
        })
        #else
        return dynamic(light: FZRGB(rgb: 0xE9E9EB), dark: FZRGB(rgb: 0x1C1C1E))
        #endif
    }()

    /// A label's ink and fill in light and in dark.
    struct LabelColors: Equatable, Sendable {
        let lightInk: FZRGB
        let lightFill: FZRGB
        let darkInk: FZRGB
        let darkFill: FZRGB

        var ink: Color { FZPalette.dynamic(light: lightInk, dark: darkInk) }
        var fill: Color { FZPalette.dynamic(light: lightFill, dark: darkFill) }
    }

    /// The label of an idea the user sent that awaits review.
    static let inReview = LabelColors(
        lightInk: FZRGB(rgb: 0x735400), lightFill: FZRGB(rgb: 0xFFF3C4),
        darkInk: FZRGB(rgb: 0xFFD60A), darkFill: FZRGB(rgb: 0x3A2A00)
    )

    /// The label of an idea the user sent that is not on the board ("My
    /// ideas"): the design's #D1D1D6 on #2C2C2E in dark.
    static let notPublished = LabelColors(
        lightInk: FZRGB(rgb: 0x48484A), lightFill: FZRGB(rgb: 0xE5E5EA),
        darkInk: FZRGB(rgb: 0xD1D1D6), darkFill: FZRGB(rgb: 0x2C2C2E)
    )

    /// The label of an idea the user sent that the team merged into another
    /// ("My ideas"): the board's "Open" blue, an idea that lives on, never
    /// the grey of one not published.
    static var merged: LabelColors { label(for: .open) }

    /// The secondary text of "My ideas" (its intro, what each row says under
    /// the title) and the branding footer's wording ("Powered by"): the
    /// design's #A1A1A6 in dark, and #6C6C70 in light, where the system's
    /// secondary label reads 3.3 to 3.5:1 on its grouped surfaces. Each
    /// reaches 4.5:1 on the page and on the card, on the screen and in a
    /// sheet (`MyIdeasTests.testTheSecondaryInkReadsOnEveryGroupedSurface`,
    /// `BrandingFooterTests.testTheWordingReachesFourAndAHalfToOneOnEveryBackground`).
    static let secondaryInkLight = FZRGB(rgb: 0x6C6C70)
    static let secondaryInkDark = FZRGB(rgb: 0xA1A1A6)
    static let secondaryInk = dynamic(light: secondaryInkLight, dark: secondaryInkDark)

    /// The label of `status`.
    static func label(for status: IdeaStatus) -> LabelColors {
        switch status {
        case .open:
            return LabelColors(lightInk: FZRGB(rgb: 0x0A4FA8), lightFill: FZRGB(rgb: 0xE3EEFF),
                               darkInk: FZRGB(rgb: 0x7DB8FF), darkFill: FZRGB(rgb: 0x0B2340))
        case .underConsideration:
            return LabelColors(lightInk: FZRGB(rgb: 0x9A1B72), lightFill: FZRGB(rgb: 0xFBE6F4),
                               darkInk: FZRGB(rgb: 0xFF8AD4), darkFill: FZRGB(rgb: 0x3A1030))
        case .planned:
            return LabelColors(lightInk: FZRGB(rgb: 0x5B34B8), lightFill: FZRGB(rgb: 0xEEE7FF),
                               darkInk: FZRGB(rgb: 0xBF9BFF), darkFill: FZRGB(rgb: 0x24183F))
        case .inProgress:
            return LabelColors(lightInk: FZRGB(rgb: 0x9A4300), lightFill: FZRGB(rgb: 0xFFEAD6),
                               darkInk: FZRGB(rgb: 0xFFB067), darkFill: FZRGB(rgb: 0x3A1F06))
        case .shipped:
            return LabelColors(lightInk: FZRGB(rgb: 0x17703A), lightFill: FZRGB(rgb: 0xE2F5E7),
                               darkInk: FZRGB(rgb: 0x4CD97B), darkFill: FZRGB(rgb: 0x0F2E1A))
        case .unlikelyToBuild:
            return LabelColors(lightInk: FZRGB(rgb: 0xB3261E), lightFill: FZRGB(rgb: 0xFDE7E6),
                               darkInk: FZRGB(rgb: 0xFF8F88), darkFill: FZRGB(rgb: 0x3D1414))
        case .closed, .unknown:
            return LabelColors(lightInk: FZRGB(rgb: 0x55555B), lightFill: FZRGB(rgb: 0xEBEBEF),
                               darkInk: FZRGB(rgb: 0xB8B8BF), darkFill: FZRGB(rgb: 0x2A2A2E))
        }
    }

    /// One colour that draws `light` in light mode and `dark` in dark mode.
    static func dynamic(light: FZRGB, dark: FZRGB) -> Color {
        #if canImport(UIKit)
        return Color(uiColor: UIColor { @Sendable traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
        #elseif canImport(AppKit)
        return Color(nsColor: NSColor(name: nil) { @Sendable appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
        #else
        return light.color
        #endif
    }
}

extension FZRGB {
    /// The 8-bit colour `0xRRGGBB`.
    init(rgb: UInt32) {
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}
