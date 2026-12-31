import SwiftUI
@_spi(Testing) import Feedzzie

/// Demo host for the Feedzzie SDK that renders the real SwiftUI views populated
/// with realistic sample data — no backend required.
///
/// `DemoMockURLProtocol` is registered **before** `Feedzzie.configure(...)` so
/// it intercepts every `/api/widget/*` request the SDK makes through
/// `URLSession.shared`. The `environment` can therefore stay `.production`; the
/// mock routes by path + method and ignores the host.
@main
struct FeedzzieExampleApp: App {
    init() {
        // FZ_DEMO_FRESH=1 starts with nothing reported or blocked and the board
        // rules not yet agreed to, by clearing the SDK's own defaults suite.
        if ProcessInfo.processInfo.environment["FZ_DEMO_FRESH"] == "1" {
            UserDefaults(suiteName: "com.feedzzie.sdk")?.removePersistentDomain(forName: "com.feedzzie.sdk")
        }
        // FZ_DEMO_MY_IDEAS=mixed: three ideas sent before "My ideas", as 0.3.0
        // kept them (`DemoMyIdeas`), for "My ideas" to show in review,
        // published and not published.
        DemoMyIdeas.seedIfAsked()

        // Must run before configure so the shared-session request for `/config`
        // (and every later request) is intercepted by the demo mock.
        URLProtocol.registerClass(DemoMockURLProtocol.self)

        try? Feedzzie.configure(apiKey: "fz_pub_demo0000")
        Feedzzie.theme.primaryColor = .init(hex: "#6366f1")

        // FZ_DEMO_THEME=custom showcases the white-label knobs: rounded type, a
        // larger corner radius, a thumbs-up vote glyph, and a warmer accent.
        if ProcessInfo.processInfo.environment["FZ_DEMO_THEME"] == "custom" {
            Feedzzie.theme.primaryColor = .init(hex: "#e8590c")
            Feedzzie.theme.fontDesign = .rounded
            Feedzzie.theme.cornerRadius = 18
            Feedzzie.theme.voteIcon = "hand.thumbsup.fill"
        }

        // FZ_DEMO_THEME=hazlo-ocean passes the accent the way the Hazlo app
        // does: its Ocean text colour, one dynamic colour that is light in dark
        // mode and has its own Increase Contrast variants. The cast vote, the
        // empty board's button and the iOS 26 ✓ lower it until white reads on it.
        if ProcessInfo.processInfo.environment["FZ_DEMO_THEME"] == "hazlo-ocean" {
            // `@Sendable`, so the provider is not main-actor isolated: SwiftUI
            // resolves colours on its render thread too.
            let ink = Color(uiColor: UIColor { @Sendable traits in
                let increased = traits.accessibilityContrast == .high
                return switch (traits.userInterfaceStyle == .dark, increased) {
                case (false, false): UIColor(red: 0x00 / 255, green: 0x71 / 255, blue: 0xC2 / 255, alpha: 1)
                case (true, false): UIColor(red: 0x1F / 255, green: 0x88 / 255, blue: 0xDB / 255, alpha: 1)
                case (false, true): UIColor(red: 0x00 / 255, green: 0x4D / 255, blue: 0x99 / 255, alpha: 1)
                case (true, true): UIColor(red: 0x60 / 255, green: 0xB5 / 255, blue: 0xFF / 255, alpha: 1)
                }
            })
            Feedzzie.theme.primaryColor = .init(light: ink, dark: ink)
        }

        // The SDK's defaults ask for the least: no comments, no email, the
        // board's rules with the first idea. The demo shows what the board can
        // do, so it turns the comments and the email on and the rules off, as
        // a host would; FZ_DEMO_COMMENTS=hide hides the comments, as a host
        // without comment moderation would, FZ_DEMO_RULES=on keeps the rules,
        // and FZ_DEMO_SDK_DEFAULTS=1 leaves all three as the SDK has them.
        let environment = ProcessInfo.processInfo.environment
        // FZ_DEMO_IDEA_UPDATES=hide turns the notifications off, as a host can.
        if environment["FZ_DEMO_IDEA_UPDATES"] == "hide" {
            Feedzzie.config.ideaUpdates = .hide
        }
        if environment["FZ_DEMO_SDK_DEFAULTS"] != "1" {
            Feedzzie.config.commentSection = environment["FZ_DEMO_COMMENTS"] == "hide" ? .hide : .show
            Feedzzie.config.emailField = .optional
            Feedzzie.config.requiresRulesAcceptance = environment["FZ_DEMO_RULES"] == "on"
        }
        // FZ_DEMO_BOARD_TITLE replaces the board's title (e.g. a host app's own
        // "Suggestions & roadmap").
        if let title = environment["FZ_DEMO_BOARD_TITLE"] {
            Feedzzie.config.boardTitle = title
        }
        // FZ_DEMO_SUPPORT_EMAIL turns on the "Report" action on each idea, as a
        // host that set its support address would.
        if let address = environment["FZ_DEMO_SUPPORT_EMAIL"] {
            Feedzzie.config.supportEmail = address
        }
        // FZ_DEMO_BRANDING=off hides "Powered by Feedzzie", as the Hazlo app
        // does.
        if environment["FZ_DEMO_BRANDING"] == "off" {
            Feedzzie.config.showBranding = false
        }
        // FZ_LEGACY_DESIGN=1 takes the kit's pre-iOS 26 branch (material tabs
        // and band, bordered "+", no subtitle) for its screenshots. They are
        // drawn by iOS 27 rather than an iOS 18 runtime, so they are an
        // approximation: iOS 27 still adds its own scroll edge effects.
        if environment["FZ_LEGACY_DESIGN"] == "1" {
            Feedzzie.forcesLegacyDesign = true
        }
        // FZ_DEMO_TABS_WATCH=<path> notes where the board's tabs are while it
        // reloads, for a UI test that cannot look during a reload.
        if let path = environment["FZ_DEMO_TABS_WATCH"] {
            DemoTabsWatch.start(writingTo: path)
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
