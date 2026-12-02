import Combine
import Foundation

/// What this device keeps off the board, and what it needs to know to do so
/// (Apple's guideline 1.2):
/// - the ideas the user reported, hidden at once;
/// - the authors the user blocked (``Idea/authorRef``), all of whose ideas are
///   hidden;
/// - the ideas this device sent, which never offer "Block author";
/// - the version of the board rules the user agreed to with their first idea
///   (``FeedzzieConfig/requiresRulesAcceptance``).
///
/// Nothing here reaches the server. Like ``SubscriptionStore``, it lives in the
/// SDK's own `UserDefaults` suite (`com.feedzzie.sdk`) under fully qualified
/// keys, so it never collides with the host app's own defaults. "Show hidden
/// ideas" on the board empties the hidden and blocked lists. A host that
/// empties the suite while the app runs empties them too (``FZSuiteCopy``):
/// the next read finds them empty, and no write brings back what it erased.
///
/// Test-injectable: pass an isolated suite (the tests' `temporarySuiteName()`,
/// a suite in a temporary folder), or `nil` to keep everything in memory, so
/// tests never touch the real store, or each other's.
@MainActor
final class BoardModerationStore: ObservableObject {
    /// The store the SDK's views use.
    static let shared = BoardModerationStore()

    /// The version of the board rules, one for all three of their texts
    /// (``SubmitIdeaView/rulesKey(for:)``): `feedzzie.rules.body`, for a
    /// board that reviews each idea before it is public,
    /// `feedzzie.rules.body.noReview`, for one that publishes it at once, and
    /// `feedzzie.rules.body.unknownApproval`, which says neither, while the
    /// SDK cannot tell. They ask the same of the user and warn of the same
    /// removal and blocking; they differ only in what they say the board does
    /// before an idea is public, which is not the user's to agree to. So
    /// nobody who agreed is asked again: not when a board turns approval on or
    /// off, not when `/config` answers, and not the users who agreed with
    /// 0.3.0, when only the first text existed. Raise it when what the user
    /// agrees to changes: the new-idea form then asks for the rules once more.
    static let rulesVersion = 1

    /// Fully qualified keys under which the lists are persisted.
    private enum Key {
        static let hiddenIdeas = "com.feedzzie.sdk.hiddenIdeaIDs"
        static let blockedAuthors = "com.feedzzie.sdk.blockedAuthorRefs"
        static let ownIdeas = "com.feedzzie.sdk.ownIdeaIDs"
        static let acceptedRulesVersion = "com.feedzzie.sdk.acceptedRulesVersion"
    }

    /// The ids of the ideas the user reported.
    private(set) var hiddenIdeaIDs: Set<String> {
        get { hidden.value }
        set {
            objectWillChange.send()
            hidden.value = newValue
        }
    }
    /// The ``Idea/authorRef`` of every author the user blocked.
    private(set) var blockedAuthorRefs: Set<String> {
        get { blocked.value }
        set {
            objectWillChange.send()
            blocked.value = newValue
        }
    }
    /// The ids of the ideas this device sent.
    private(set) var ownIdeaIDs: Set<String> {
        get { own.value }
        set {
            objectWillChange.send()
            own.value = newValue
        }
    }
    /// The rules version the user agreed to, or `nil` before their first idea.
    private(set) var acceptedRulesVersion: Int? {
        get { rules.value }
        set {
            objectWillChange.send()
            rules.value = newValue
        }
    }

    private let hidden: FZSuiteCopy<Set<String>>
    private let blocked: FZSuiteCopy<Set<String>>
    private let own: FZSuiteCopy<Set<String>>
    private let rules: FZSuiteCopy<Int?>

    /// - Parameter defaults: the backing store. Defaults to the SDK's suite
    ///   (`com.feedzzie.sdk`), falling back to `.standard` if it can't be
    ///   opened; `nil` keeps everything in memory.
    init(defaults: UserDefaults? = SubscriptionStore.defaultSuite()) {
        hidden = FZSuiteCopy(strings: Key.hiddenIdeas, in: defaults)
        blocked = FZSuiteCopy(strings: Key.blockedAuthors, in: defaults)
        own = FZSuiteCopy(strings: Key.ownIdeas, in: defaults)
        rules = FZSuiteCopy(
            Key.acceptedRulesVersion,
            in: defaults,
            decode: { $0 as? Int },
            encode: { version -> Any? in version.map { $0 as Any } }
        )
    }

    // MARK: - What the board shows

    /// Whether `idea` shows: it was not reported and its author is not blocked.
    func isVisible(_ idea: Idea) -> Bool {
        guard !hiddenIdeaIDs.contains(idea.id) else { return false }
        guard let authorRef = idea.authorRef else { return true }
        return !blockedAuthorRefs.contains(authorRef)
    }

    /// `ideas` without the reported ones and those of blocked authors, in
    /// their order. The idea with `keptID`, whose detail is open, stays until
    /// the detail closes: its row is the navigation link that presented the
    /// detail, and without it the detail could not close.
    func visible(_ ideas: [Idea], keeping keptID: String? = nil) -> [Idea] {
        guard hasHiddenIdeas else { return ideas }
        return ideas.filter { $0.id == keptID || isVisible($0) }
    }

    /// Whether anything is hidden or blocked: the board then offers "Show
    /// hidden ideas".
    var hasHiddenIdeas: Bool {
        !hiddenIdeaIDs.isEmpty || !blockedAuthorRefs.isEmpty
    }

    // MARK: - Report and block

    /// Hides `idea` on this device, as soon as the user reports it.
    func hide(_ idea: Idea) {
        hiddenIdeaIDs.insert(idea.id)
        hidden.write()
    }

    /// Whether `idea` offers "Block author": the server sent who wrote it, and
    /// it is not one this device sent.
    func canBlockAuthor(of idea: Idea) -> Bool {
        guard let authorRef = idea.authorRef, !authorRef.isEmpty else { return false }
        return !ownIdeaIDs.contains(idea.id)
    }

    /// Blocks whoever sent `idea`: all their ideas stop showing on this device.
    func blockAuthor(of idea: Idea) {
        guard canBlockAuthor(of: idea), let authorRef = idea.authorRef else { return }
        blockedAuthorRefs.insert(authorRef)
        blocked.write()
    }

    /// Shows every reported idea and every blocked author's ideas again.
    func showHiddenIdeas() {
        hiddenIdeaIDs = []
        blockedAuthorRefs = []
        hidden.write()
        blocked.write()
    }

    // MARK: - Ideas this device sent

    /// Records `ideaID` as sent from this device, so it never offers "Block
    /// author".
    func markOwn(_ ideaID: String) {
        ownIdeaIDs.insert(ideaID)
        own.write()
    }

    // MARK: - Board rules

    /// Whether the new-idea form must ask the user to agree to the rules of
    /// `version`: they never agreed, or agreed to another version.
    func needsRulesAcceptance(version: Int = BoardModerationStore.rulesVersion) -> Bool {
        acceptedRulesVersion != version
    }

    /// Records that the user agreed to the rules of `version`, after their
    /// idea was sent.
    func acceptRules(version: Int = BoardModerationStore.rulesVersion) {
        acceptedRulesVersion = version
        rules.write()
    }
}
