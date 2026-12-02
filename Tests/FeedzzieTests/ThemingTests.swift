import XCTest
@testable import Feedzzie

/// Theming / white-label (S5): the defaults must preserve the current look, and
/// the `showBranding` server default must respect an explicit integrator override.
final class ThemingTests: XCTestCase {

    @MainActor
    func testThemeDefaultsPreserveCurrentLook() {
        let theme = FeedzzieTheme()
        XCTAssertEqual(theme.cornerRadius, 10)
        XCTAssertEqual(theme.fontDesign, .default)
        XCTAssertEqual(theme.density, .standard)
        XCTAssertEqual(theme.voteIcon, "chevron.up")
    }

    @MainActor
    func testCompactDensityTightensSpacing() {
        var theme = FeedzzieTheme()
        theme.density = .compact
        XCTAssertLessThan(
            theme.spacing(16),
            FeedzzieTheme().spacing(16),
            "compact density must reduce spacing vs standard"
        )
    }

    @MainActor
    func testShowBrandingDefaultsToTrue() {
        XCTAssertTrue(FeedzzieConfig().showBranding, "branding footer shows by default (free tier)")
    }

    @MainActor
    func testShowBrandingServerDefaultAppliesWhenNotOverridden() {
        var config = FeedzzieConfig()
        config.applyServerDefault(showBranding: false)
        XCTAssertFalse(config.showBranding, "server show_branding:false applies when un-overridden")
    }

    @MainActor
    func testShowBrandingIntegratorOverrideWins() {
        var config = FeedzzieConfig()
        config.showBranding = true                       // explicit integrator override (white-label off)
        config.applyServerDefault(showBranding: false)   // server default must NOT clobber it
        XCTAssertTrue(config.showBranding, "explicit integrator override wins over the server default")
    }
}
