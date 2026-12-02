// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Feedzzie",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v16),
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "Feedzzie",
            targets: ["Feedzzie"]
        ),
    ],
    targets: [
        .target(
            name: "Feedzzie",
            resources: [
                .copy("Resources/PrivacyInfo.xcprivacy"),
                // `.process` compiles the String Catalog into per-locale
                // `.lproj` resources inside Bundle.module, with `en` as the
                // source/fallback language (see `defaultLocalization` above).
                .process("Resources/Localizable.xcstrings"),
                // The Feedzzie sign the branding footer draws: SVGs in an
                // asset catalog, compiled with their vector data kept.
                .process("Resources/Brand.xcassets"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        // Runs when the test bundle loads, before any test: it points the
        // SDK's suite at a temporary folder (Tests/FeedzzieTests/
        // TemporaryDefaults.swift). Tests only; in no product.
        .target(
            name: "FeedzzieTestsHook",
            path: "Tests/FeedzzieTestsHook"
        ),
        .testTarget(
            name: "FeedzzieTests",
            dependencies: ["Feedzzie", "FeedzzieTestsHook"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ]
)
