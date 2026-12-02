import CoreGraphics
import SwiftUI
import XCTest
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
@testable import Feedzzie

/// FeedzzieKit 0.1.3: the white text and glyphs the board draws on the accent —
/// a vote the user has cast and the submit sheet's "Submit" from iOS 26; since
/// 0.2.0 also the chosen status tab, the detail's cast vote and the board's
/// "Suggest an idea" — reach 4.5:1, or 7:1 with Increase Contrast, in light
/// and in dark.
///
/// The colours are the accents Hazlo passes the board, its text accent in its
/// five themes, on which 0.1.2 drew white at 3.0–3.75:1 in dark and 2.2:1
/// with Increase Contrast.
final class FilledInkContrastTests: XCTestCase {

    override func tearDown() {
        MainActor.assumeIsolated { Feedzzie.theme = FeedzzieTheme() }
        super.tearDown()
    }

    /// One of the four appearances the board is drawn in.
    struct Appearance: CustomStringConvertible {
        let scheme: ColorScheme
        let contrast: ColorSchemeContrast

        var description: String {
            "\(scheme == .dark ? "dark" : "light")\(contrast == .increased ? " + Increase Contrast" : "")"
        }

        var minimum: Double { contrast == .increased ? 7 : 4.5 }

        static let all = [
            Appearance(scheme: .light, contrast: .standard),
            Appearance(scheme: .dark, contrast: .standard),
            Appearance(scheme: .light, contrast: .increased),
            Appearance(scheme: .dark, contrast: .increased),
        ]
    }

    /// One of Hazlo's accents in one appearance, with white's ratio on it as
    /// measured on 0.1.2.
    struct Case: CustomStringConvertible {
        let theme: String
        let appearance: Appearance
        let hex: String
        let whiteRatio: Double

        var description: String { "\(theme) \(hex), \(appearance)" }
        var color: FZRGB { FZRGB(hex: hex) }
    }

    /// Hazlo's text accent, by theme, in the order of ``Appearance/all``.
    static let cases: [Case] = [
        ("default", ["#377A61", "#4E9177", "#0D5942", "#78BCA0"], [5.10, 3.72, 8.32, 2.21]),
        ("ocean", ["#0071C2", "#1F88DB", "#004D99", "#60B5FF"], [5.07, 3.75, 8.33, 2.20]),
        ("forest", ["#4F784F", "#739E73", "#2E5730", "#8EBA8D"], [5.08, 3.06, 8.33, 2.20]),
        ("sunset", ["#BB4A0A", "#E8733F", "#922700", "#FF9264"], [5.13, 3.02, 8.36, 2.20]),
        ("lavender", ["#7E59C2", "#9470DB", "#5F379D", "#BD9EFF"], [5.13, 3.75, 8.33, 2.21]),
    ].flatMap { theme, hexes, ratios in
        zip(Appearance.all, zip(hexes, ratios)).map { appearance, value in
            Case(theme: theme, appearance: appearance, hex: value.0, whiteRatio: value.1)
        }
    }

    /// One theme's accent as Hazlo passes it to the board: its text accent,
    /// one dynamic colour whose four variants are that theme's hexes, chosen
    /// by the appearance it resolves in. The provider is `@Sendable`, so it is
    /// not main-actor isolated: SwiftUI resolves colours on its render thread
    /// too.
    static func dynamicAccent(_ theme: String) -> Color {
        let variants = cases.filter { $0.theme == theme }
        func variant(dark: Bool, increased: Bool) -> FZRGB {
            variants.first {
                ($0.appearance.scheme == .dark) == dark && ($0.appearance.contrast == .increased) == increased
            }!.color
        }
        let light = variant(dark: false, increased: false)
        let dark = variant(dark: true, increased: false)
        let lightIncreased = variant(dark: false, increased: true)
        let darkIncreased = variant(dark: true, increased: true)
        #if canImport(UIKit)
        return Color(uiColor: UIColor { @Sendable traits in
            let rgb = switch (traits.userInterfaceStyle == .dark, traits.accessibilityContrast == .high) {
            case (false, false): light
            case (true, false): dark
            case (false, true): lightIncreased
            case (true, true): darkIncreased
            }
            return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
        #else
        return Color(nsColor: NSColor(name: nil) { @Sendable appearance in
            let names: [NSAppearance.Name] = [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]
            let rgb = switch appearance.bestMatch(from: names) ?? .aqua {
            case .darkAqua: dark
            case .accessibilityHighContrastAqua: lightIncreased
            case .accessibilityHighContrastDarkAqua: darkIncreased
            default: light
            }
            return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
        #endif
    }

    // MARK: - The derivation

    /// The ratios match the ones measured on 0.1.2, so these are those colours:
    /// white on them fails in dark, with and without Increase Contrast.
    func testWhiteOnHazlosAccentsMeasuresTheRatiosOf012() {
        for c in Self.cases {
            let ratio = c.color.contrastRatio(with: .white)
            XCTAssertEqual(ratio, c.whiteRatio, accuracy: 0.005, "\(c)")
            XCTAssertEqual(ratio >= c.appearance.minimum, c.appearance.scheme == .light, "\(c): \(ratio)")
        }
    }

    /// The fill under white reaches the floor in every appearance; an accent
    /// white already reaches is kept exactly, and a lowered one keeps its hue.
    func testTheFillUnderWhiteReachesTheFloorInEveryAppearance() {
        for c in Self.cases {
            let fill = FZFilledInk.fill(under: c.color, minimumContrast: c.appearance.minimum)
            let ratio = fill.contrastRatio(with: .white)
            XCTAssertGreaterThanOrEqual(ratio, c.appearance.minimum, "\(c): fill \(fill.hex)")
            if c.whiteRatio >= c.appearance.minimum {
                XCTAssertEqual(fill, c.color, "\(c): an accent that already carries white is kept")
            } else {
                XCTAssertEqual(FZOKLCH(fill).hue, FZOKLCH(c.color).hue, accuracy: 0.1, "\(c): fill \(fill.hex)")
            }
        }
    }

    /// The SDK's own default indigo (4.47:1 under white) and colours far from
    /// Hazlo's also get a fill that carries white.
    func testAnyAccentGetsAFillThatCarriesWhite() {
        for hex in ["#6366F1", "#FFFFFF", "#FFD60A", "#34C759", "#00C7BE", "#FF2D55", "#8E8E93", "#000000"] {
            for minimum in [4.5, 7] {
                let fill = FZFilledInk.fill(under: FZRGB(hex: hex), minimumContrast: minimum)
                XCTAssertGreaterThanOrEqual(fill.contrastRatio(with: .white), minimum, "\(hex) at \(minimum):1 → \(fill.hex)")
            }
        }
    }

    /// The fill reads the dynamic accent as SwiftUI draws it in each of the
    /// four appearances, Increase Contrast included, and is the fill derived
    /// from that variant: each appearance's own hex wherever the platform
    /// draws it (see ``drawnVariant(_:in:)``).
    @MainActor
    func testTheFillResolvesTheDynamicAccentInItsAppearance() throws {
        guard #available(iOS 17, macOS 14, *) else {
            throw XCTSkip("Reading how SwiftUI draws a colour needs iOS 17 / macOS 14.")
        }
        for c in Self.cases {
            let accent = Self.dynamicAccent(c.theme)
            let (scheme, contrast) = (c.appearance.scheme, c.appearance.contrast)
            let drawn = try drawnVariant(accent, in: c.appearance)
            if Self.drawsOwnVariant(c.appearance) {
                XCTAssertTrue(drawn.isClose(to: c.color), "\(c): SwiftUI draws \(drawn.hex)")
            }
            let resolved = try XCTUnwrap(FZRGB(accent, scheme: scheme, contrast: contrast), "\(c)")
            XCTAssertTrue(resolved.isClose(to: drawn), "\(c): read as \(resolved.hex), drawn as \(drawn.hex)")

            let fill = try XCTUnwrap(FZRGB(FZFilledInk.fill(accent, scheme: scheme, contrast: contrast), scheme: scheme, contrast: contrast), "\(c)")
            let expected = FZFilledInk.fill(under: drawn, minimumContrast: c.appearance.minimum)
            XCTAssertTrue(fill.isClose(to: expected), "\(c): \(fill.hex), expected \(expected.hex)")
        }
    }

    // MARK: - The three places

    /// A cast vote: the pill's fill is the derived one and its chevron and
    /// count are white, for every theme's dynamic accent in every appearance.
    @MainActor
    func testACastVoteDrawsWhiteOnAFillThatCarriesIt() throws {
        guard #available(iOS 17, macOS 14, *) else {
            throw XCTSkip("Reading how SwiftUI draws a colour needs iOS 17 / macOS 14.")
        }
        for c in Self.cases {
            let accent = Self.dynamicAccent(c.theme)
            let pill = VoteButton(count: 13, isVoted: true, tint: accent) {}
            let drawn = try drawnVariant(accent, in: c.appearance)
            let fill = FZFilledInk.fill(under: drawn, minimumContrast: c.appearance.minimum)
            try assertDrawsWhite(on: fill, pill, c)
        }
    }

    /// The board's round "+": the same, on the system's prominent button (the
    /// pre-iOS 26 branch: `ImageRenderer` does not draw the glass one; both
    /// take the same tint and ink). On macOS 15 that button is an AppKit
    /// control, which `ImageRenderer` draws as its yellow placeholder; on
    /// macOS 27 it draws the button itself. macOS 26 is not measured, so it
    /// skips there too.
    @MainActor
    func testTheBoardsNewIdeaButtonDrawsWhiteOnAFillThatCarriesIt() throws {
        guard #available(iOS 17, macOS 27, *) else {
            throw XCTSkip("ImageRenderer draws the prominent button on iOS 17 and macOS 27; on macOS 15 it is an AppKit control, drawn as a placeholder.")
        }
        for c in Self.cases {
            let accent = Self.dynamicAccent(c.theme)
            let button = FZNewIdeaButton(title: FZStrings.string("feedzzie.list.newIdea"), tint: accent, isModernOS: false) {}
            let drawn = try drawnVariant(accent, in: c.appearance)
            let fill = FZFilledInk.fill(under: drawn, minimumContrast: c.appearance.minimum)
            try assertDrawsWhite(on: fill, button, c)
        }
    }

    /// The detail's cast vote: white on the accent lowered under white, for
    /// every theme's dynamic accent in every appearance. (Until 0.2.2 the
    /// chosen status tab did the same; it is on glass now, in the primary
    /// ink: `BoardLoadFailureTests.testEveryTabWritesItsNameInThePrimaryInk`.)
    @MainActor
    func testTheDetailsCastVoteDrawsWhiteOnAFillThatCarriesIt() throws {
        guard #available(iOS 17, macOS 14, *) else {
            throw XCTSkip("Reading how SwiftUI draws a colour needs iOS 17 / macOS 14.")
        }
        Feedzzie.config.allowUndoVote = false
        defer { Feedzzie.config = FeedzzieConfig() }
        for c in Self.cases {
            let accent = Self.dynamicAccent(c.theme)
            let drawn = try drawnVariant(accent, in: c.appearance)
            let fill = FZFilledInk.fill(under: drawn, minimumContrast: c.appearance.minimum)
            let vote = FZLargeVoteButton(count: 43, isVoted: true, tint: accent) {}
                .frame(width: 320)
            try assertDrawsWhite(on: fill, vote, c)
        }
    }

    /// The submit sheet's "Submit", which iOS 26 draws white on a prominent
    /// fill of its tint: that tint is the accent lowered under white. Built
    /// outside a window, the button reads the light, standard-contrast
    /// appearance, where white fails on Hazlo's dark-mode accents and on the
    /// default indigo. A bar button given no accent keeps the inherited tint.
    @MainActor
    func testTheSubmitSheetsConfirmIsTintedWithAFillThatCarriesWhite() throws {
        let accents = Self.cases.filter { $0.appearance.scheme == .dark }.map(\.color) + [FZRGB(hex: "#6366F1")]
        for accent in accents {
            let lowered = FZFilledInk.fill(under: accent, minimumContrast: 4.5)
            XCTAssertNotEqual(lowered, accent, accent.hex)
            let button = FZToolbarRoleButton(.confirm, title: "Submit", fill: accent.color) {}
            let tint = try XCTUnwrap(button.prominentTint.flatMap { FZRGB($0, scheme: .light, contrast: .standard) }, accent.hex)
            XCTAssertTrue(tint.isClose(to: lowered), "\(accent.hex): \(tint.hex), expected \(lowered.hex)")
        }
        XCTAssertNil(FZToolbarRoleButton(.close, title: "Done") {}.prominentTint)
    }

    /// "Submit" on that fill is drawn in white: the system's own ink on a
    /// prominent bar button is light cyan on iOS 27, at 4.1–4.4:1 on the
    /// lowered fill, so the enabled "Submit" given a fill carries
    /// ``FZFilledInk/ink`` with the prominent glass style. With no fill it is
    /// the bar's own text button.
    @MainActor
    func testTheSubmitSheetsConfirmDrawsItsTitleInWhite() throws {
        #if compiler(>=6.2)
        guard #available(iOS 26, macOS 26, *) else {
            throw XCTSkip("The Liquid Glass bar buttons need iOS 26 / macOS 26.")
        }
        let accent = FZRGB(hex: "#1F88DB").color
        let body = FZToolbarRoleButton(.confirm, title: "Submit", fill: accent, isModernOS: true) {}.body

        XCTAssertTrue(reflectedValues(of: Image.self, in: body).isEmpty)
        XCTAssertEqual(reflectedValues(of: Color.self, in: body).filter { $0 == FZFilledInk.ink }.count, 1)
        XCTAssertEqual(reflectedValues(of: GlassProminentButtonStyle.self, in: body).count, 1)
        XCTAssertTrue(reflectedValues(of: ButtonRole.self, in: body).isEmpty)
        XCTAssertEqual(reflectedStrings(in: body), ["Submit"])

        let system = FZToolbarRoleButton(.confirm, title: "Submit", isModernOS: true) {}.body
        XCTAssertEqual(reflectedValues(of: Button<Text>.self, in: system).count, 1)
        XCTAssertTrue(reflectedValues(of: GlassProminentButtonStyle.self, in: system).isEmpty)
        #else
        throw XCTSkip("Built without the iOS 26 SDK: only the text branch exists.")
        #endif
    }

    // MARK: - Measuring

    /// `accent` as SwiftUI itself draws it in `appearance`.
    @available(iOS 17, macOS 14, *)
    @MainActor
    private func drawnVariant(_ accent: Color, in appearance: Appearance,
                              file: StaticString = #filePath, line: UInt = #line) throws -> FZRGB {
        var environment = EnvironmentValues()
        environment.colorScheme = appearance.scheme
        environment._colorSchemeContrast = appearance.contrast
        let srgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB), file: file, line: line)
        let components = try XCTUnwrap(
            accent.resolve(in: environment).cgColor.converted(to: srgb, intent: .defaultIntent, options: nil)?.components,
            "\(appearance): it resolves", file: file, line: line
        )
        return FZRGB(red: Double(components[0]), green: Double(components[1]), blue: Double(components[2]))
    }

    /// Whether a dynamic colour draws the variant of `appearance` itself. iOS
    /// takes Increase Contrast from the view's traits, so it always does;
    /// macOS takes it from the system setting alone (no public API makes an
    /// `NSAppearance` high-contrast), so there it does in light and in dark.
    static func drawsOwnVariant(_ appearance: Appearance) -> Bool {
        #if canImport(UIKit)
        return true
        #else
        return appearance.contrast == .standard
        #endif
    }

    /// Renders `view` in `c`'s appearance and checks what it drew: its most
    /// common opaque colour is `fill` (to the nearest step of 8-bit rounding),
    /// its ink — the pixel that stands out most from that fill — is white, and
    /// white on `fill` reaches the floor.
    @MainActor
    private func assertDrawsWhite<V: View>(on fill: FZRGB, _ view: V, _ c: Case,
                                           file: StaticString = #filePath, line: UInt = #line) throws {
        let renderer = ImageRenderer(content: view
            .environment(\.colorScheme, c.appearance.scheme)
            .environment(\._colorSchemeContrast, c.appearance.contrast))
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.cgImage, "\(c): it renders", file: file, line: line)
        let pixels = try XCTUnwrap(opaquePixels(in: image), "\(c): its pixels read", file: file, line: line)
        let counts = Dictionary(pixels.map { ($0, 1) }, uniquingKeysWith: +)
        let drawnFill = try XCTUnwrap(counts.max { $0.value < $1.value }?.key, "\(c): it draws", file: file, line: line)
        let ink = try XCTUnwrap(pixels.max { $0.contrastRatio(with: drawnFill) < $1.contrastRatio(with: drawnFill) },
                                file: file, line: line)

        XCTAssertTrue(drawnFill.isClose(to: fill), "\(c): fill \(drawnFill.hex), expected \(fill.hex)", file: file, line: line)
        XCTAssertTrue(ink.isClose(to: .white), "\(c): ink \(ink.hex) on \(drawnFill.hex)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(fill.contrastRatio(with: .white), c.appearance.minimum,
                                    "\(c): white on \(fill.hex)", file: file, line: line)
    }

    /// The fully opaque pixels of `image`, in sRGB.
    private func opaquePixels(in image: CGImage) -> [FZRGB]? {
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                      bytesPerRow: width * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return stride(from: 0, to: bytes.count, by: 4).compactMap { i in
            guard bytes[i + 3] == 255 else { return nil }
            return FZRGB(red: Double(bytes[i]) / 255, green: Double(bytes[i + 1]) / 255, blue: Double(bytes[i + 2]) / 255)
        }
    }
}

private extension FZRGB {
    init(hex: String) {
        let value = UInt64(hex.dropFirst(), radix: 16) ?? 0
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    var hex: String {
        String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }

    /// Within two 8-bit steps of `other` on every channel: rendering and
    /// converting to sRGB round each channel.
    func isClose(to other: FZRGB) -> Bool {
        [abs(red - other.red), abs(green - other.green), abs(blue - other.blue)].allSatisfy { $0 <= 2.0 / 255 }
    }
}
