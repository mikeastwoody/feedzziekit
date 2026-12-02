import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// White text and glyphs on a solid fill of the accent — a vote the user has
/// cast, the chosen status tab, the board's "Suggest an idea", the submit
/// sheet's "Submit" from iOS 26 — and the fill under them.
///
/// The ink is always white and the fill moves: it is the colour with its OKLCH
/// lightness lowered in steps of 0.02, hue and chroma kept, until white reaches
/// 4.5:1 on it, or 7:1 with Increase Contrast, in light and in dark. A colour
/// white already reaches is drawn exactly as given. The accent alone cannot
/// serve both uses: it is also the text colour on the sheet, which keeps it
/// light in dark mode, and white on such a colour measures about 3:1.
enum FZFilledInk {
    /// The text and glyphs on the fill.
    static let ink = Color.white

    /// The contrast white needs on the fill: 4.5:1, or 7:1 with Increase Contrast.
    static func minimumContrast(_ contrast: ColorSchemeContrast) -> Double {
        contrast == .increased ? 7 : 4.5
    }

    /// The fill under white for `color` as it resolves in `scheme` and
    /// `contrast`: `color` itself when white already reaches
    /// ``minimumContrast(_:)`` on it (or it cannot be read as sRGB), otherwise
    /// the derived ``fill(under:minimumContrast:)``.
    @MainActor
    static func fill(_ color: Color, scheme: ColorScheme, contrast: ColorSchemeContrast) -> Color {
        guard let resolved = FZRGB(color, scheme: scheme, contrast: contrast) else { return color }
        let minimum = minimumContrast(contrast)
        guard resolved.contrastRatio(with: .white) < minimum else { return color }
        return fill(under: resolved, minimumContrast: minimum).color
    }

    /// `color` with its OKLCH lightness lowered in steps of 0.02, hue and chroma
    /// kept, until white reaches `minimum` on it; `color` itself if it already
    /// does.
    static func fill(under color: FZRGB, minimumContrast minimum: Double) -> FZRGB {
        guard color.contrastRatio(with: .white) < minimum else { return color }
        let base = FZOKLCH(color)
        var candidate = color
        for step in 1...50 {
            candidate = base.shiftingLightness(by: -0.02 * Double(step)).rgb()
            if candidate.contrastRatio(with: .white) >= minimum { return candidate }
        }
        return candidate
    }
}

// MARK: - sRGB

/// An opaque colour in sRGB, each channel 0…1 (gamma encoded, the 8-bit value
/// over 255): what ``FZFilledInk`` measures and derives.
struct FZRGB: Hashable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    static let white = FZRGB(red: 1, green: 1, blue: 1)

    /// `color` as it draws in `scheme` and `contrast` — a dynamic colour takes
    /// the variant of that appearance — or `nil` when it has no sRGB value.
    /// On macOS an appearance cannot be made high-contrast: Increase Contrast
    /// comes from the system setting, through the app's own appearance when it
    /// has `scheme`. Channels outside 0…1 (a Display P3 colour) are clamped.
    @MainActor
    init?(_ color: Color, scheme: ColorScheme, contrast: ColorSchemeContrast) {
        #if canImport(UIKit)
        let traits = UITraitCollection(traitsFrom: [
            UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light),
            UITraitCollection(accessibilityContrast: contrast == .increased ? .high : .normal),
        ])
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard UIColor(color).resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        else { return nil }
        self.init(clampingRed: red, green: green, blue: blue)
        #elseif canImport(AppKit)
        let name: NSAppearance.Name = scheme == .dark ? .darkAqua : .aqua
        let app = NSApp?.effectiveAppearance
        guard let appearance = app?.bestMatch(from: [.aqua, .darkAqua]) == name ? app : NSAppearance(named: name)
        else { return nil }
        var components: (CGFloat, CGFloat, CGFloat)?
        appearance.performAsCurrentDrawingAppearance {
            if let srgb = NSColor(color).usingColorSpace(.sRGB) {
                components = (srgb.redComponent, srgb.greenComponent, srgb.blueComponent)
            }
        }
        guard let (red, green, blue) = components else { return nil }
        self.init(clampingRed: red, green: green, blue: blue)
        #else
        return nil
        #endif
    }

    private init(clampingRed red: CGFloat, green: CGFloat, blue: CGFloat) {
        func clamped(_ value: CGFloat) -> Double { min(max(Double(value), 0), 1) }
        self.init(red: clamped(red), green: clamped(green), blue: clamped(blue))
    }

    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }

    /// WCAG 2.x relative luminance.
    var relativeLuminance: Double {
        0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue)
    }

    /// WCAG 2.x contrast ratio with `other`, from 1 to 21.
    func contrastRatio(with other: FZRGB) -> Double {
        let (first, second) = (relativeLuminance, other.relativeLuminance)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    static func linear(_ component: Double) -> Double {
        component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
    }
}

// MARK: - OKLCH

/// A colour in OKLCH (Björn Ottosson's OKLab in polar coordinates): perceived
/// lightness, chroma and hue. ``FZFilledInk`` lowers only its lightness.
struct FZOKLCH: Equatable, Sendable {
    /// Perceived lightness, 0…1.
    let lightness: Double
    let chroma: Double
    /// Hue in radians.
    let hue: Double

    init(lightness: Double, chroma: Double, hue: Double) {
        self.lightness = lightness
        self.chroma = chroma
        self.hue = hue
    }

    init(_ color: FZRGB) {
        let r = FZRGB.linear(color.red), g = FZRGB.linear(color.green), b = FZRGB.linear(color.blue)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let labL = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let labA = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let labB = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        self.init(lightness: labL, chroma: (labA * labA + labB * labB).squareRoot(), hue: atan2(labB, labA))
    }

    /// The same hue and chroma at another lightness, never below 0.
    func shiftingLightness(by delta: Double) -> FZOKLCH {
        FZOKLCH(lightness: max(lightness + delta, 0), chroma: chroma, hue: hue)
    }

    /// The nearest 8-bit sRGB colour of this lightness and hue: a colour outside
    /// sRGB loses chroma (bisected) until it fits, instead of clipping its
    /// channels, which would shift its hue.
    func rgb() -> FZRGB {
        var fitted = chroma
        if !Self.fits(linearSRGB(chroma: chroma)) {
            var inside = 0.0
            var outside = chroma
            for _ in 0..<40 {
                let middle = (inside + outside) / 2
                if Self.fits(linearSRGB(chroma: middle)) {
                    inside = middle
                } else {
                    outside = middle
                }
            }
            fitted = inside
        }
        let channels = linearSRGB(chroma: fitted)
        func encoded(_ component: Double) -> Double {
            let c = min(max(component, 0), 1)
            let gamma = c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
            return (gamma * 255).rounded() / 255
        }
        return FZRGB(red: encoded(channels.red), green: encoded(channels.green), blue: encoded(channels.blue))
    }

    /// Whether linear sRGB channels fit the gamut. The 1e-6 margin keeps an 8-bit
    /// colour with a channel at 255 inside: it comes back from OKLab about 5e-8
    /// above 1.
    private static func fits(_ channels: (red: Double, green: Double, blue: Double)) -> Bool {
        [channels.red, channels.green, channels.blue].allSatisfy { $0 >= -1e-6 && $0 <= 1 + 1e-6 }
    }

    private func linearSRGB(chroma: Double) -> (red: Double, green: Double, blue: Double) {
        let a = chroma * cos(hue)
        let b = chroma * sin(hue)
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        return (
            red: 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            green: -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            blue: -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        )
    }
}
