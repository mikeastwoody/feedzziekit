import CoreGraphics
import SwiftUI
import XCTest
@testable import Feedzzie

/// FeedzzieKit Unreleased: the "Powered by Feedzzie" footer carries the
/// Feedzzie sign before its text: a vector image in the package's resources in
/// indigo `#6366F1` with a white arrow, the same in light and dark; "Feedzzie"
/// is in bold in the primary ink and the wording around it in the secondary
/// ink, which reaches 4.5:1 on every background the footer is drawn on, in
/// every language; it is at least 44 pt tall at every text size, and kept to
/// its own width it can stand anywhere. Nothing of it is pinned any
/// more: the 0.1.2 opaque bar is gone, and the footer ends each screen's
/// content.
final class BrandingFooterTests: XCTestCase {

    override func tearDown() {
        MainActor.assumeIsolated { Feedzzie.config = FeedzzieConfig() }
        super.tearDown()
    }

    // MARK: - The sign

    /// Both drawings of the sign load from the package's asset catalog: the
    /// bubble in indigo `#6366F1`, the arrow in white and nothing around the
    /// bubble, in light and in dark alike.
    @MainActor
    func testTheSignIsIndigoWithAWhiteArrowInLightAndDark() throws {
        for name in ["FeedzzieSignSmall", "FeedzzieSign"] {
            for scheme in [ColorScheme.light, .dark] {
                let context = "\(name), \(scheme)"
                let sign = Image(name, bundle: .module)
                    .resizable()
                    .frame(width: 64, height: 64)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: sign)
                renderer.scale = 1
                let image = try XCTUnwrap(renderer.cgImage, "\(context): the sign renders")
                let pixels = try XCTUnwrap(Pixels(image), context)
                // In the sign's own 64 × 64 grid: the bubble left of the arrow,
                // the arrow's tip, and the corner outside the bubble.
                assertColor(pixels.at(10, 28), is: (99, 102, 241), "\(context): the bubble")
                assertColor(pixels.at(32, 24), is: (255, 255, 255), "\(context): the arrow")
                XCTAssertLessThan(pixels.at(1, 1).a, 10, "\(context): outside the bubble")
            }
        }
    }

    /// Up to 24 pt the sign is the drawing with the thicker arrow, as the
    /// mark's rules ask; larger, the regular one.
    @MainActor
    func testTheSignHasTheThickerArrowUpTo24Points() {
        XCTAssertEqual(FeedzzieBrandingFooter.signImageName(side: 15), "FeedzzieSignSmall")
        XCTAssertEqual(FeedzzieBrandingFooter.signImageName(side: 24), "FeedzzieSignSmall")
        XCTAssertEqual(FeedzzieBrandingFooter.signImageName(side: 25), "FeedzzieSign")
        XCTAssertEqual(FeedzzieBrandingFooter.signImageName(side: 50), "FeedzzieSign")
    }

    // MARK: - The text

    /// In every language "Feedzzie" stays literal, once, where the wording
    /// puts it, in bold in the primary ink; the rest is in the secondary ink,
    /// and the text reads exactly as the catalog's string.
    @MainActor
    func testEveryLanguageShowsFeedzzieInBoldInThePrimaryInk() throws {
        for language in ["en", "es", "pt", "uk", "de", "cs", "fr", "nb", "pl", "sv", "it", "nl"] {
            let path = try XCTUnwrap(Bundle.module.path(forResource: language, ofType: "lproj"), language)
            let bundle = try XCTUnwrap(Bundle(path: path), language)
            let wording = bundle.localizedString(forKey: "feedzzie.branding.poweredBy", value: nil, table: nil)
            XCTAssertEqual(wording.components(separatedBy: "Feedzzie").count, 2, "\(language): \"\(wording)\" names Feedzzie once")

            let styled = FeedzzieBrandingFooter.styled(wording)
            XCTAssertEqual(String(styled.characters), wording, language)
            var brandRuns = 0
            for run in styled.runs {
                let piece = String(styled[run.range].characters)
                let ink = run[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self]
                if piece == "Feedzzie" {
                    brandRuns += 1
                    XCTAssertEqual(run.inlinePresentationIntent, .stronglyEmphasized, "\(language): \"\(piece)\" is bold")
                    XCTAssertEqual(ink, Color.primary, "\(language): \"\(piece)\" is in the primary ink")
                } else {
                    XCTAssertNil(run.inlinePresentationIntent, "\(language): \"\(piece)\" is not bold")
                    XCTAssertEqual(ink, FZPalette.secondaryInk, "\(language): \"\(piece)\" is in the secondary ink")
                }
            }
            XCTAssertEqual(brandRuns, 1, "\(language): \"\(wording)\"")
        }
    }

    /// The wording's secondary ink reaches 4.5:1 on each background the
    /// footer is drawn on, as sampled from the simulator's screenshots beside
    /// it: white and black under the board's list and the roadmap, #F2F2F7
    /// and #1C1C1E under the new-idea sheet's form. The system's secondary
    /// label (#3C3C43 at 60 %) reads 3.4:1 and 3.3:1 there in light.
    func testTheWordingReachesFourAndAHalfToOneOnEveryBackground() {
        let light: [(String, UInt32)] = [("the board and the roadmap", 0xFFFFFF), ("the new-idea sheet", 0xF2F2F7)]
        let dark: [(String, UInt32)] = [("the board and the roadmap", 0x000000), ("the new-idea sheet", 0x1C1C1E)]
        for (place, background) in light {
            let ratio = FZPalette.secondaryInkLight.contrastRatio(with: FZRGB(rgb: background))
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "light, \(place): \(ratio)")
        }
        for (place, background) in dark {
            let ratio = FZPalette.secondaryInkDark.contrastRatio(with: FZRGB(rgb: background))
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "dark, \(place): \(ratio)")
        }
    }

    // MARK: - The row

    /// It is at least 44 pt tall at the default text size and at the largest.
    @MainActor
    func testTheFooterIsAtLeast44PointsTallAtEveryTextSize() throws {
        Feedzzie.config.showBranding = true
        for size in [DynamicTypeSize.large, .accessibility5] {
            let footer = FeedzzieBrandingFooter()
                .frame(width: 320)
                .environment(\.dynamicTypeSize, size)
            let renderer = ImageRenderer(content: footer)
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.cgImage, "\(size): the footer renders")
            XCTAssertGreaterThanOrEqual(image.height, 44, "\(size)")
        }
    }

    /// It stands on its own, to be placed anywhere: kept to its own width it
    /// is narrower than a phone and still 44 pt tall.
    @MainActor
    func testTheFooterKeptToItsOwnWidthIsCompactAnd44PointsTall() throws {
        Feedzzie.config.showBranding = true
        let renderer = ImageRenderer(content: FeedzzieBrandingFooter().fixedSize())
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage, "the footer renders")
        XCTAssertGreaterThanOrEqual(image.height, 44)
        XCTAssertLessThan(image.width, 320, "\(image.width) pt wide")
    }

    // MARK: - Pixels

    private func assertColor(
        _ pixel: (r: Int, g: Int, b: Int, a: Int),
        is expected: (Int, Int, Int),
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let close = abs(pixel.r - expected.0) <= 3 && abs(pixel.g - expected.1) <= 3
            && abs(pixel.b - expected.2) <= 3 && pixel.a > 250
        XCTAssertTrue(close, "\(message): \(pixel), expected \(expected)", file: file, line: line)
    }

    /// An image's sRGB pixels, the top row first.
    private struct Pixels {
        let width: Int
        let bytes: [UInt8]

        init?(_ image: CGImage) {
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
            self.width = width
            self.bytes = bytes
        }

        func at(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
            let i = (y * width + x) * 4
            return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]), Int(bytes[i + 3]))
        }
    }
}
