import SwiftUI
import Feedzzie

/// Step 4 of the integration guide (docs/integration/ios.md): configure the
/// SDK once, as the app starts, then choose what the board asks and how it
/// looks (step 7).
@main
struct QuickStartApp: App {
    init() {
        #if DEBUG
        // Not part of the integration: what the UI tests ask at launch, such
        // as a stub server instead of feedzzie.com (TestHooks.swift).
        TestHooks.apply()
        #endif

        do {
            // Your board's public key (step 3). Never a secret fz_live_ key.
            // This one is the "QuickStart test" board on feedzzie.com, which
            // reviews every idea before it is public: put your own here.
            try Feedzzie.configure(apiKey: "fz_pub_f99ad57a21c2eb8b0c99cc52d15fc8e1c3b2e3a54e1f71f73d8a016819f1b0a5")
        } catch {
            assertionFailure("Feedzzie: \(error.localizedDescription)")
        }
        Feedzzie.config.supportEmail = "support@example.com"

        Feedzzie.theme.primaryColor = .init(light: .teal, dark: .mint)
        Feedzzie.theme.fontDesign = .rounded
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
