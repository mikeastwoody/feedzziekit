import XCTest
@testable import Feedzzie

/// Every shipped language carries the same keys as English, with the same
/// format specifiers, and the vote count follows each language's plural
/// rules. The `pending_review` status is translated like
/// the others.
final class LocalizationTests: XCTestCase {

    private static let languages = ["en", "es", "pt", "uk", "de", "cs", "fr", "nb", "pl", "sv", "it", "nl"]
    private static let missing = "\u{1}MISSING\u{1}"

    private func lproj(_ language: String) throws -> Bundle {
        let path = try XCTUnwrap(
            Bundle.module.path(forResource: language, ofType: "lproj"),
            "\(language).lproj is not in the SDK resource bundle"
        )
        return try XCTUnwrap(Bundle(path: path))
    }

    private func catalogKeys() throws -> [String] {
        // The source of truth for the key list is the English table.
        let url = try XCTUnwrap(try lproj("en").url(forResource: "Localizable", withExtension: "strings"))
        let table = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
        return table.keys.sorted()
    }

    private func specifiers(_ string: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: "%(?:\\d+\\$)?(?:lld|@|d)")
        let range = NSRange(string.startIndex..., in: string)
        return regex.matches(in: string, range: range).map { String(string[Range($0.range, in: string)!]) }.sorted()
    }

    func testEveryLanguageTranslatesEveryKey() throws {
        let keys = try catalogKeys()
        XCTAssertGreaterThanOrEqual(keys.count, 70)
        for language in Self.languages {
            let bundle = try lproj(language)
            for key in keys {
                let value = bundle.localizedString(forKey: key, value: Self.missing, table: nil)
                XCTAssertNotEqual(value, Self.missing, "\(language) is missing \(key)")
                XCTAssertFalse(value.trimmingCharacters(in: .whitespaces).isEmpty, "\(language) \(key) is empty")
            }
        }
    }

    /// `pending_review`, a new idea waiting for moderation, has its own label
    /// in every language instead of the raw status in English ("Pending Review").
    func testPendingReviewStatusIsTranslatedInEveryLanguage() throws {
        let key = "feedzzie.status.pendingReview"
        let english = try lproj("en").localizedString(forKey: key, value: Self.missing, table: nil)
        XCTAssertEqual(english, "Pending review")
        for language in Self.languages where language != "en" {
            let value = try lproj(language).localizedString(forKey: key, value: Self.missing, table: nil)
            XCTAssertNotEqual(value, Self.missing, "\(language) is missing \(key)")
            XCTAssertNotEqual(value, english, "\(language) shows the English label")
        }
    }

    /// The badge labels `pending_review` from the catalog, as it does the other
    /// statuses. The status still decodes as ``IdeaStatus/unknown(_:)``, and a
    /// status with no key keeps its title-cased raw value.
    @MainActor
    func testStatusBadgeLabelsPendingReviewFromTheCatalog() {
        let status = IdeaStatus(rawValue: "pending_review")
        XCTAssertEqual(status, .unknown("pending_review"))
        XCTAssertEqual(StatusBadge.label(for: status), FZStrings.string("feedzzie.status.pendingReview"))
        XCTAssertNotEqual(StatusBadge.label(for: status), "Pending Review")
        XCTAssertEqual(StatusBadge.label(for: .unknown("needs_more_info")), "Needs More Info")
    }

    func testFormatSpecifiersMatchEnglish() throws {
        let en = try lproj("en")
        for language in Self.languages where language != "en" {
            let bundle = try lproj(language)
            for key in try catalogKeys() {
                let source = en.localizedString(forKey: key, value: nil, table: nil)
                let translated = bundle.localizedString(forKey: key, value: nil, table: nil)
                // Plural keys come back as the stringsdict-driven `%#@…@` token,
                // checked by `testCountStringsFollowPluralRules`.
                guard !translated.contains("%#@") else { continue }
                XCTAssertEqual(specifiers(translated), specifiers(source), "\(language) \(key): \(translated)")
            }
        }
    }

    /// FeedzzieKit 0.2.2: the board's subtitle, "12 ideas", follows each
    /// language's plural rules too.
    func testIdeaCountFollowsPluralRules() throws {
        let expected: [String: [Int: String]] = [
            "en": [1: "1 idea", 12: "12 ideas"],
            "es": [1: "1 idea", 12: "12 ideas"],
            "pt": [1: "1 ideia", 2: "2 ideias"],
            "de": [1: "1 Idee", 2: "2 Ideen"],
            "fr": [0: "0 idée", 1: "1 idée", 2: "2 idées"],
            "nb": [1: "1 idé", 2: "2 ideer"],
            "sv": [1: "1 idé", 2: "2 idéer"],
            "cs": [1: "1 nápad", 3: "3 nápady", 5: "5 nápadů"],
            "pl": [1: "1 pomysł", 3: "3 pomysły", 5: "5 pomysłów", 22: "22 pomysły"],
            "uk": [1: "1 ідея", 3: "3 ідеї", 5: "5 ідей", 21: "21 ідея"],
            "it": [0: "0 idee", 1: "1 idea", 2: "2 idee"],
            "nl": [0: "0 ideeën", 1: "1 idee", 2: "2 ideeën"],
        ]
        for (language, cases) in expected {
            let template = try lproj(language).localizedString(forKey: "feedzzie.list.ideaCount", value: nil, table: nil)
            for (count, text) in cases {
                XCTAssertEqual(String(format: template, locale: Locale(identifier: language), count), text, "\(language) with \(count)")
            }
        }
    }

    func testCountStringsFollowPluralRules() throws {
        let expected: [String: [Int: String]] = [
            "cs": [1: "1 hlas", 2: "2 hlasy", 5: "5 hlasů", 21: "21 hlasů"],
            "pl": [1: "1 głos", 2: "2 głosy", 5: "5 głosów", 12: "12 głosów", 22: "22 głosy"],
            "fr": [0: "0 vote", 1: "1 vote", 2: "2 votes"],
            "sv": [1: "1 röst", 2: "2 röster"],
            "nb": [1: "1 stemme", 2: "2 stemmer"],
            // Since 0.2.0 the count shows on the detail's vote button too.
            "en": [1: "1 vote", 2: "2 votes"],
            "es": [1: "1 voto", 2: "2 votos"],
            "pt": [1: "1 voto", 2: "2 votos"],
            "de": [1: "1 Stimme", 2: "2 Stimmen"],
            "uk": [1: "1 голос", 3: "3 голоси", 5: "5 голосів", 21: "21 голос"],
            "it": [0: "0 voti", 1: "1 voto", 2: "2 voti"],
            "nl": [0: "0 stemmen", 1: "1 stem", 2: "2 stemmen"],
        ]
        for (language, cases) in expected {
            let bundle = try lproj(language)
            let template = bundle.localizedString(forKey: "feedzzie.vote.count", value: nil, table: nil)
            for (count, text) in cases {
                let rendered = String(format: template, locale: Locale(identifier: language), count)
                XCTAssertEqual(rendered, text, "\(language) with \(count)")
            }
        }
    }
}
