import Foundation

/// Localized-string lookups for the Feedzzie SDK.
///
/// All user-facing copy lives in `Resources/Localizable.xcstrings` (a String
/// Catalog) shipped inside the package, translated into the languages the
/// README's "Localization" section lists, with English as the source/fallback
/// language. Keys are English-ish dotted identifiers (e.g.
/// `feedzzie.comments.send`); the values are translated.
///
/// Lookups resolve against ``Bundle/module`` — the resource bundle SPM generates
/// for this target. iOS only picks a translation for a language the host app
/// declares in its `CFBundleLocalizations`, so a host that does not list a
/// language gets English. If a key is missing in the active locale,
/// `Bundle.module` falls back to the catalog's source language (English).
enum FZStrings {
    /// Looks up a localized string for `key` in the package's catalog.
    ///
    /// - Parameters:
    ///   - key: the catalog key (also used as the fallback value).
    ///   - comment: a translator-facing note (kept here for documentation; the
    ///     catalog stores its own comments).
    static func string(_ key: String, comment: StaticString = "") -> String {
        // `value: key` ensures the literal key (never an empty string) surfaces
        // if the catalog is somehow stripped; in practice Bundle.module resolves
        // to the translated value, falling back to English (the source language).
        NSLocalizedString(key, bundle: .module, value: key, comment: String(describing: comment))
    }

    /// Looks up a format string and applies `args` (for counts / interpolation).
    static func format(_ key: String, _ args: CVarArg...) -> String {
        let template = string(key)
        return String(format: template, locale: .current, arguments: args)
    }
}
