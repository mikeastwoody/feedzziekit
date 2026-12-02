import SwiftUI

/// Visual theming for the Feedzzie UI.
///
/// The UI agent reads ``primaryColor`` and resolves the right `Color` for the
/// active `ColorScheme`. The default is derived from the project's
/// `config.primary_color` hex when ``Feedzzie/configure(apiKey:environment:)``
/// has loaded the remote config; until then it falls back to a sensible indigo.
@MainActor
public struct FeedzzieTheme: Sendable {
    /// The accent color, with separate light/dark variants.
    ///
    /// Assigning to this from integrator code marks it as an explicit override,
    /// so a later async server default (fetched by
    /// ``Feedzzie/configure(apiKey:environment:)``) will not clobber it.
    ///
    /// Passing a color other than the default to `init` counts as assigning it.
    /// Passing the default, ``ColorPair/feedzzieDefault``, counts as not set, so
    /// a `/config` that resolves later sets it: to keep the default against the
    /// server, assign it. The SDK keeps no copy of the server's color, so a
    /// whole ``FeedzzieTheme`` with the default, assigned after it resolves,
    /// overwrites the server's value until the next
    /// ``Feedzzie/configure(apiKey:environment:)``: build it alongside
    /// `configure`, or assign single properties.
    public var primaryColor: ColorPair {
        didSet { _primaryColorOverridden = true }
    }

    /// `true` once the integrator has explicitly assigned ``primaryColor``, or
    /// has passed `init` a value other than the default. While it is `false`, a
    /// server default can apply.
    internal private(set) var _primaryColorOverridden = false

    /// Corner radius applied to the rounded surfaces of the UI — the vote pill,
    /// the roadmap cards, banners, and the capsule micro-badges. The default of
    /// `10` reproduces the original look (on the short micro-badges a
    /// `RoundedRectangle` at this radius clamps to a capsule, so they stay
    /// pill-shaped). Raise it for softer, more rounded chrome or lower it for a
    /// boxier feel.
    public var cornerRadius: CGFloat = 10

    /// Typeface design applied to the Feedzzie views (e.g. `.rounded`, `.serif`,
    /// `.monospaced`). Left at `.default`, Feedzzie inherits the host app's font
    /// design exactly as before — the modifier is only applied for a non-default
    /// value, so the out-of-the-box appearance is unchanged.
    public var fontDesign: Font.Design = .default

    /// Vertical rhythm of the UI. ``Density/compact`` tightens the primary
    /// paddings, list-row insets and section spacing to roughly 70% via
    /// ``spacing(_:)``; ``Density/standard`` (the default) leaves them exactly
    /// as they were.
    public var density: Density = .standard

    /// The SF Symbol the ``VoteButton`` and every vote-count glyph render.
    /// Defaults to the original `"chevron.up"`; swap it for another symbol
    /// (e.g. `"arrow.up"`, `"hand.thumbsup.fill"`, `"heart.fill"`) to rebrand
    /// the upvote affordance.
    public var voteIcon: String = "chevron.up"

    /// Creates a theme.
    ///
    /// A `primaryColor` other than the default is the integrator's value, and
    /// `/config` never replaces it. Passing the default counts as not set, so a
    /// `/config` that resolves later sets it; assigned after `/config` resolves,
    /// the default overwrites the server's value (``primaryColor``).
    public init(
        primaryColor: ColorPair = .feedzzieDefault,
        cornerRadius: CGFloat = 10,
        fontDesign: Font.Design = .default,
        density: Density = .standard,
        voteIcon: String = "chevron.up"
    ) {
        self.primaryColor = primaryColor
        self._primaryColorOverridden = primaryColor != .feedzzieDefault
        self.cornerRadius = cornerRadius
        self.fontDesign = fontDesign
        self.density = density
        self.voteIcon = voteIcon
    }

    /// Vertical-rhythm presets for the UI.
    public enum Density: Sendable, Equatable {
        /// The original spacing (multiplier `1.0`).
        case standard
        /// Tighter spacing (multiplier `0.7`), for information-dense layouts.
        case compact
    }

    /// Scales a base spacing/padding value by the active ``density``.
    ///
    /// Views route their primary paddings through this so a single ``density``
    /// switch tightens the whole layout consistently. ``Density/standard``
    /// returns `base` unchanged (preserving the original look); ``Density/compact``
    /// returns `base * 0.7`.
    public func spacing(_ base: CGFloat) -> CGFloat {
        switch density {
        case .standard: return base
        case .compact: return base * 0.7
        }
    }

    /// Applies a server-derived default for ``primaryColor`` **without** marking
    /// it as an integrator override, and only if the integrator has not already
    /// set it explicitly. Called from the best-effort `/config` fetch kicked off
    /// by ``Feedzzie/configure(apiKey:environment:)``; an explicit integrator
    /// value always wins regardless of when the fetch resolves.
    internal mutating func applyServerDefault(primaryColor value: ColorPair) {
        guard !_primaryColorOverridden else { return }
        self.primaryColor = value
        _primaryColorOverridden = false
    }

    /// A light/dark pair of SwiftUI colors, resolved by `ColorScheme`.
    ///
    /// Use `.init(light:dark:)` for explicit control, or `.init(_:)` /
    /// `.init(hex:)` when a single color should be used in both schemes.
    public struct ColorPair: Sendable, Equatable {
        public var light: Color
        public var dark: Color

        public init(light: Color, dark: Color) {
            self.light = light
            self.dark = dark
        }

        /// Same color in both schemes.
        public init(_ color: Color) {
            self.light = color
            self.dark = color
        }

        /// Builds a pair from a hex string (e.g. `"#6366f1"`), used in both
        /// schemes. Falls back to the default indigo if the hex is malformed.
        public init(hex: String) {
            let color = Color(feedzzieHex: hex) ?? Self.fallback
            self.light = color
            self.dark = color
        }

        /// Resolves the appropriate color for the given scheme.
        public func resolve(for scheme: ColorScheme) -> Color {
            scheme == .dark ? dark : light
        }

        private static let fallback = Color(feedzzieHex: "#6366f1")!

        /// Default Feedzzie accent (indigo `#6366f1`).
        public static let feedzzieDefault = ColorPair(Color(feedzzieHex: "#6366f1")!)
    }
}

extension Color {
    /// Creates a `Color` from a hex string such as `"#6366f1"`, `"6366f1"`, or
    /// `"#RRGGBBAA"`. Returns `nil` if the string is not valid hex.
    init?(feedzzieHex hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }

        guard cleaned.count == 6 || cleaned.count == 8,
              let value = UInt64(cleaned, radix: 16)
        else { return nil }

        let r, g, b, a: Double
        if cleaned.count == 6 {
            r = Double((value & 0xFF0000) >> 16) / 255
            g = Double((value & 0x00FF00) >> 8) / 255
            b = Double(value & 0x0000FF) / 255
            a = 1
        } else {
            r = Double((value & 0xFF00_0000) >> 24) / 255
            g = Double((value & 0x00FF_0000) >> 16) / 255
            b = Double((value & 0x0000_FF00) >> 8) / 255
            a = Double(value & 0x0000_00FF) / 255
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

extension View {
    /// Applies a ``FeedzzieTheme/fontDesign`` to a view tree, backward-compatibly.
    ///
    /// The `.fontDesign(_:)` modifier is iOS 16.1+ (the package floor is iOS
    /// 16.0), so this no-ops on iOS 16.0. It is also a no-op for `.default`, so
    /// the out-of-the-box theme leaves the host app's inherited font design
    /// untouched — only a custom, non-default design is applied.
    @ViewBuilder
    func feedzzieFontDesign(_ design: Font.Design) -> some View {
        if design != .default, #available(iOS 16.1, macOS 13, tvOS 16.1, watchOS 9.1, *) {
            self.fontDesign(design)
        } else {
            self
        }
    }
}
