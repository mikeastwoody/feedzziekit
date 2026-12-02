import Foundation

/// An idea this device sent that awaits the team's review: what the board
/// needs to show it to whoever sent it, with an "In review" label, until it is
/// public.
public struct PendingIdea: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let title: String
    public let description: String?
    /// When this device sent it. The board stops showing it
    /// ``PendingIdeaStore/lifetime`` later.
    public let submittedAt: Date
}

/// The ideas this device sent that await review on a board that reviews each
/// idea before it is public.
///
/// The approved list never carries them, so without this record a new idea
/// would vanish from the board of whoever sent it. Each one stays until the
/// server lists it, says it is approved or gone (rejected, deleted or private)
/// when the board opens, or ``lifetime`` passes.
///
/// Only the ideas' ids reach the server, to ask how their review stands
/// (`GET /api/widget/ideas/status`). Like ``BoardModerationStore``, the record
/// lives in the SDK's own `UserDefaults` suite (`com.feedzzie.sdk`) under a
/// fully qualified key, and only on the device that sent the ideas. A host
/// that empties the suite while the app runs empties it too
/// (``FZSuiteCopy``).
///
/// Test-injectable: pass an isolated suite, or `nil` to keep everything in
/// memory, and a clock.
@MainActor
final class PendingIdeaStore {
    /// The store the SDK's views use.
    static let shared = PendingIdeaStore()

    /// How long an idea awaiting review shows at most: 90 days, whatever the
    /// server says. A safety net: the server says when an idea is approved or
    /// gone, but only the 20 most recent ideas are asked about.
    static let lifetime: TimeInterval = 90 * 24 * 60 * 60

    private enum Key {
        static let pendingIdeas = "com.feedzzie.sdk.pendingIdeas"
    }

    /// The ideas awaiting review, newest first, expired ones included until
    /// the next ``active()``.
    private var ideas: [PendingIdea] {
        get { ideasCopy.value }
        set { ideasCopy.value = newValue }
    }

    private let ideasCopy: FZSuiteCopy<[PendingIdea]>
    private let now: () -> Date

    /// - Parameters:
    ///   - defaults: the backing store. Defaults to the SDK's suite
    ///     (`com.feedzzie.sdk`); `nil` keeps everything in memory.
    ///   - now: the clock that dates and expires the ideas.
    init(defaults: UserDefaults? = SubscriptionStore.defaultSuite(), now: @escaping () -> Date = Date.init) {
        self.now = now
        ideasCopy = FZSuiteCopy(
            Key.pendingIdeas,
            in: defaults,
            decode: { ($0 as? Data).flatMap { try? JSONDecoder().decode([PendingIdea].self, from: $0) } ?? [] },
            encode: { try? JSONEncoder().encode($0) }
        )
    }

    /// The ideas awaiting review that still show, newest first. Forgets the
    /// expired ones.
    func active() -> [PendingIdea] {
        let cutoff = now().addingTimeInterval(-Self.lifetime)
        let kept = ideas.filter { $0.submittedAt > cutoff }
        if kept.count != ideas.count {
            ideas = kept
            write()
        }
        return kept
    }

    /// Records `idea`, just sent, as awaiting review.
    func add(_ idea: Idea) {
        guard !ideas.contains(where: { $0.id == idea.id }) else { return }
        ideas.insert(
            PendingIdea(id: idea.id, title: idea.title, description: idea.description, submittedAt: now()),
            at: 0
        )
        write()
    }

    /// Forgets the ideas with these ids: the server listed them, or said they
    /// are approved or gone.
    func remove(_ ids: Set<String>) {
        let kept = ideas.filter { !ids.contains($0.id) }
        guard kept.count != ideas.count else { return }
        ideas = kept
        write()
    }

    private func write() {
        ideasCopy.write()
    }
}
