import Combine
import Foundation

/// A vote or a vote removed that got no answer: the state the person wants
/// for the idea, sent again later (``UnsentWritesStore``).
struct FZUnsentVote: Codable, Sendable, Hashable {
    let ideaID: String
    /// `true` for a vote, `false` for a vote removed.
    let voted: Bool
    /// When the person cast it (the last time, for one idea).
    let savedAt: Date
}

/// An idea that got no answer, or a 409, when the person sent it, kept to
/// send again later with its `Idempotency-Key`, or that the board refused
/// when it was.
struct FZUnsentIdea: Codable, Sendable, Hashable, Identifiable {
    enum State: String, Codable, Sendable {
        /// Waiting to be sent.
        case pending
        /// The board refused it when it was sent again: kept only to say so in
        /// "My ideas", never sent again.
        case rejected

        /// A state this SDK does not know reads as rejected: it is never sent
        /// again, so it can never be stored twice.
        init(from decoder: any Decoder) throws {
            let value = try? decoder.singleValueContainer().decode(String.self)
            self = value.flatMap(State.init(rawValue:)) ?? .rejected
        }
    }

    /// The `Idempotency-Key` of every attempt to send it: a UUID.
    let key: String
    let title: String
    let description: String?
    /// The email the person wrote in the form, if any.
    let email: String?
    /// When the person sent it.
    let savedAt: Date
    var state: State
    /// ``BoardCopyStore/fingerprint(apiKey:baseURL:)`` of the board it was
    /// sent to: it is sent again only to that board. `nil` reads as any.
    var fingerprint: String?

    var id: String { key }
}

/// What one write sent again came to.
enum FZResendOutcome: Equatable, Sendable {
    /// The server has it, or agrees with it: forget it.
    case done
    /// The server decided otherwise (a vote: forgotten; an idea: rejected).
    case refused
    /// No answer, a 429, or a 409 on an idea: keep it and everything after
    /// it, and stop.
    case stop
}

/// The records an idea that reaches the server goes into, as when the person
/// sends it: ``BoardModerationStore/markOwn(_:)``, ``SentIdeaStore``, the
/// ideas "Notifications" follows (``FZIdeaUpdatesReader``) and, while it
/// awaits review, ``PendingIdeaStore``.
@MainActor
struct FZIdeaRecords {
    let moderation: BoardModerationStore
    let sent: SentIdeaStore
    let pending: PendingIdeaStore
    let updates: FZIdeaUpdatesReader

    /// - Parameter updates: the ideas followed for "Notifications";
    ///   `nil` keeps them in memory, for a test that does not look at them.
    init(
        moderation: BoardModerationStore,
        sent: SentIdeaStore,
        pending: PendingIdeaStore,
        updates: FZIdeaUpdatesReader? = nil
    ) {
        self.moderation = moderation
        self.sent = sent
        self.pending = pending
        self.updates = updates ?? FZIdeaUpdatesReader(
            store: IdeaUpdateStore(defaults: nil),
            sent: sent,
            pending: pending,
            moderation: moderation
        )
    }

    /// The records the SDK's views use.
    static var shared: FZIdeaRecords {
        FZIdeaRecords(moderation: .shared, sent: .shared, pending: .shared, updates: .shared)
    }

    /// Records `posted`, which the server just created.
    func record(_ posted: PostedIdea) {
        moderation.markOwn(posted.idea.id)
        sent.record(posted.idea, pending: posted.pending)
        updates.follow(sent: posted)
        if posted.pending == true {
            pending.add(posted.idea)
        }
    }
}

/// The board a re-send goes through for the votes of the ideas it shows, so a
/// vote sent again is drawn and reconciled as a tap is.
@MainActor
protocol FZUnsentVoteBoard: AnyObject, Sendable {
    /// Whether the board shows the idea `ideaID` now, in its tab and order
    /// or in another one.
    func shows(ideaID: String) -> Bool
    /// Sends `vote` again as a tap on its row would, and says how it ended.
    func resendVote(_ vote: FZUnsentVote) async -> FZResendOutcome
    /// The server created `posted`, an idea sent again.
    func didResend(_ posted: PostedIdea)
}

/// The votes and ideas that got no answer, kept on this device and sent again
/// later, without ever being stored twice.
///
/// **What is kept.** A write gets no answer when its connection fails (a
/// cancelled request aside) or the server answers a 5xx; an idea is kept too
/// on a 409, the server still writing an earlier request with its key. Any
/// other answer (400, 401, 403, 404, 409 on a vote, 429) is the server's and
/// the write is handled as it always was. Per idea, the vote state the person
/// wants and when they chose it (``maxVotes`` at most); per idea sent, its
/// `Idempotency-Key`, title, description, the email the person wrote, when
/// they sent it and whether the board refused it (``maxIdeas`` at most). Each
/// entry lives ``lifetime`` at most.
///
/// **When it is sent again.** At two moments when the SDK already talks to
/// the server, with no watch on the network: just after the board's first
/// page loads, and when `configure`'s `/config` answers. One re-send at a
/// time, shared (``resend(using:anonymousID:records:board:)``), in the order
/// the person made them; a write with no answer, a 429 or a 409 on an idea
/// stops it and keeps everything. A write is never sent again at once after a
/// timeout: the client never repeats a write, and the queue waits for the next
/// moment.
///
/// - Votes: a vote is `POST /api/widget/votes`, done on a 201 or a 409 (the
///   server has it); a vote removed is `DELETE`, done on a 2xx or a 404. Any
///   other answer forgets it: the server decided. The server keeps one vote per
///   idea and person, so a vote sent twice counts once.
/// - Ideas: `POST /api/widget/ideas` with the same `Idempotency-Key` as every
///   earlier attempt, so a server that honours it stores the idea once. A
///   2xx records it as when it was sent, and forgets it; a 409 (an earlier
///   request with that key still being written) keeps it and stops, like no
///   answer; any other answer marks it refused, for "My ideas" to say so.
///
/// Like the SDK's other stores it lives in the SDK's own `UserDefaults` suite
/// (`com.feedzzie.sdk`) under fully qualified keys, only on this device. A
/// host that empties the suite while the app runs empties it too
/// (``FZSuiteCopy``): nothing erased is sent again or written back.
///
/// Test-injectable: pass an isolated suite, or `nil` to keep everything in
/// memory, and a clock.
@MainActor
final class UnsentWritesStore: ObservableObject {
    /// The store the SDK's views use.
    static let shared = UnsentWritesStore()

    /// The most votes kept: the newest 100.
    static let maxVotes = 100
    /// The most ideas kept: the newest 10.
    static let maxIdeas = 10
    /// How long an entry is kept at most: 30 days.
    static let lifetime: TimeInterval = 30 * 24 * 60 * 60

    enum Key {
        static let votes = "com.feedzzie.sdk.unsentVotes"
        static let ideas = "com.feedzzie.sdk.unsentIdeas"
    }

    /// The votes waiting to be sent, oldest first, one per idea.
    private(set) var votes: [FZUnsentVote] {
        get { votesCopy.value }
        set { votesCopy.value = newValue }
    }
    /// The ideas waiting to be sent or refused, oldest first. Each change the
    /// store makes goes to ``ideasChanges``, so "My ideas" follows a re-send
    /// that ends while it is open.
    private(set) var ideas: [FZUnsentIdea] {
        get { ideasCopy.value }
        set {
            objectWillChange.send()
            ideasCopy.value = newValue
            ideasChanges.send(newValue)
        }
    }

    /// ``ideas`` after each change the store makes to them.
    let ideasChanges = PassthroughSubject<[FZUnsentIdea], Never>()

    private let votesCopy: FZSuiteCopy<[FZUnsentVote]>
    private let ideasCopy: FZSuiteCopy<[FZUnsentIdea]>

    /// The re-send running now, if any: a re-send asked for while it runs
    /// waits for it instead of sending again.
    private var running: Task<Void, Never>?

    /// How many votes the server has taken outside a board so far: a board
    /// notes it before it asks for its page (``votesTakenOutsideBoard(after:)``).
    /// Only in memory.
    private(set) var votesTakenSoFar = 0
    /// The ideas of the last votes the server took outside a board, numbered
    /// by ``votesTakenSoFar``.
    private var votesTakenOutsideBoard: [(number: Int, ideaID: String)] = []

    private let defaults: UserDefaults?
    private let now: () -> Date

    /// - Parameters:
    ///   - defaults: the backing store. Defaults to the SDK's suite
    ///     (`com.feedzzie.sdk`); `nil` keeps everything in memory.
    ///   - now: the clock that dates and expires the entries.
    init(defaults: UserDefaults? = SubscriptionStore.defaultSuite(), now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        votesCopy = FZSuiteCopy(list: Key.votes, in: defaults)
        ideasCopy = FZSuiteCopy(list: Key.ideas, in: defaults)
        dropExpired()
    }

    /// Whether the entries are written to a suite rather than kept in memory.
    var persists: Bool { defaults != nil }

    /// Whether a re-send is running now.
    var isResending: Bool { running != nil }

    // MARK: - Votes

    /// The vote state waiting to be sent for `ideaID`, or `nil`.
    func vote(for ideaID: String) -> FZUnsentVote? {
        dropExpired()
        return votes.first { $0.ideaID == ideaID }
    }

    /// Keeps `voted` as the state the person wants for `ideaID`, dated now,
    /// in place of an earlier one.
    func saveVote(ideaID: String, voted: Bool) {
        votes.removeAll { $0.ideaID == ideaID }
        votes.append(FZUnsentVote(ideaID: ideaID, voted: voted, savedAt: now()))
        if votes.count > Self.maxVotes {
            votes.removeFirst(votes.count - Self.maxVotes)
        }
        writeVotes()
    }

    /// Forgets the vote of `ideaID`: it reached the server.
    func removeVote(ideaID: String) {
        guard votes.contains(where: { $0.ideaID == ideaID }) else { return }
        votes.removeAll { $0.ideaID == ideaID }
        writeVotes()
    }

    // MARK: - Ideas

    /// The ideas for "My ideas", newest first: waiting to be sent, or refused.
    var ideasNewestFirst: [FZUnsentIdea] {
        dropExpired()
        return ideas.reversed()
    }

    /// Keeps an idea that got no answer, or a 409, to send it again with `key`
    /// to the board `fingerprint`
    /// (``BoardCopyStore/fingerprint(apiKey:baseURL:)``).
    func saveIdea(key: String, title: String, description: String?, email: String?, fingerprint: String? = nil) {
        ideas.removeAll { $0.key == key }
        ideas.append(FZUnsentIdea(
            key: key, title: title, description: description, email: email, savedAt: now(), state: .pending,
            fingerprint: fingerprint
        ))
        while ideas.count > Self.maxIdeas {
            // A refused one goes first: it is only a notice.
            if let refused = ideas.firstIndex(where: { $0.state == .rejected }) {
                ideas.remove(at: refused)
            } else {
                ideas.removeFirst()
            }
        }
        writeIdeas()
    }

    /// Forgets the idea sent with `key`: the server has it.
    func removeIdea(key: String) {
        guard ideas.contains(where: { $0.key == key }) else { return }
        ideas.removeAll { $0.key == key }
        writeIdeas()
    }

    /// The key of the idea with `title` and `description` waiting to be sent
    /// to the board `fingerprint`, if any: sent again with that key, the same
    /// idea is stored once.
    func keyOfIdeaWaiting(title: String, description: String?, to fingerprint: String?) -> String? {
        dropExpired()
        return ideas.last {
            $0.state == .pending && $0.title == title && $0.description == description && Self.goes($0, to: fingerprint)
        }?.key
    }

    /// Marks the idea sent with `key` refused: it is not sent again.
    func markRejected(key: String) {
        guard let index = ideas.firstIndex(where: { $0.key == key }) else { return }
        ideas[index].state = .rejected
        writeIdeas()
    }

    // MARK: - Sending again

    /// Whether anything waits to be sent to the board `fingerprint` (to any
    /// board, without one).
    func hasWritesToSend(to fingerprint: String? = nil) -> Bool {
        dropExpired()
        return !votes.isEmpty || ideas.contains { $0.state == .pending && Self.goes($0, to: fingerprint) }
    }

    /// Whether the idea sent with `key` still waits to be sent.
    private func waits(_ key: String) -> Bool {
        ideas.contains { $0.key == key && $0.state == .pending }
    }

    /// Whether `idea` is sent again to the board `fingerprint`.
    private static func goes(_ idea: FZUnsentIdea, to fingerprint: String?) -> Bool {
        guard let fingerprint, let own = idea.fingerprint else { return true }
        return own == fingerprint
    }

    /// Sends again what waits, oldest first, through `client` as
    /// `anonymousID`; the votes of the ideas `board` shows go through it, as
    /// a tap does. Stops at the first write with no answer, a 429 or a 409 on
    /// an idea, keeping it and everything after it. An idea goes only to the
    /// board it was sent to.
    ///
    /// One re-send at a time: while one runs, this waits for it and sends
    /// nothing more, so a write that just got no answer is not sent again at
    /// once. The re-send runs in its own task: a caller that goes away does
    /// not cut it short.
    ///
    /// A vote the server takes outside `board` (the board does not show its
    /// idea, or `/config` started the re-send) counts in
    /// ``votesTakenSoFar``: a board whose page was asked for before shows a
    /// count without it, and reads its page again.
    func resend(
        using client: FeedzzieAPIClient,
        anonymousID: String,
        records: FZIdeaRecords,
        board: FZUnsentVoteBoard? = nil
    ) async {
        if let running {
            await running.value
            return
        }
        guard hasWritesToSend(to: client.boardFingerprint) else { return }
        let task = Task { await sendAll(using: client, anonymousID: anonymousID, records: records, board: board) }
        running = task
        await task.value
        running = nil
    }

    /// The ideas whose votes the server took outside a board after
    /// ``votesTakenSoFar`` was `number`.
    func votesTakenOutsideBoard(after number: Int) -> Set<String> {
        Set(votesTakenOutsideBoard.filter { $0.number > number }.map(\.ideaID))
    }

    private enum Write {
        case vote(FZUnsentVote)
        case idea(FZUnsentIdea)

        var savedAt: Date {
            switch self {
            case .vote(let vote): vote.savedAt
            case .idea(let idea): idea.savedAt
            }
        }
    }

    private func sendAll(
        using client: FeedzzieAPIClient,
        anonymousID: String,
        records: FZIdeaRecords,
        board: FZUnsentVoteBoard?
    ) async {
        dropExpired()
        let fingerprint = client.boardFingerprint
        let pendingIdeas = ideas.filter { $0.state == .pending && Self.goes($0, to: fingerprint) }
        let writes = (votes.map(Write.vote) + pendingIdeas.map(Write.idea))
            .sorted { $0.savedAt < $1.savedAt }
        for write in writes {
            switch write {
            case .vote(let sent):
                // A tap may have sent or changed it meanwhile.
                guard vote(for: sent.ideaID) == sent else { continue }
                let outcome: FZResendOutcome
                if let board, board.shows(ideaID: sent.ideaID) {
                    outcome = await board.resendVote(sent)
                } else {
                    outcome = await Self.send(sent, using: client, anonymousID: anonymousID)
                    if outcome == .done { noteTakenOutsideBoard(sent.ideaID) }
                }
                guard outcome != .stop else { return }
                if vote(for: sent.ideaID) == sent {
                    removeVote(ideaID: sent.ideaID)
                }
            case .idea(let idea):
                // An erase may have emptied the queue meanwhile.
                guard waits(idea.key) else { continue }
                switch await Self.send(idea, using: client, anonymousID: anonymousID) {
                case .success(let posted):
                    guard waits(idea.key) else { continue }
                    // Recorded before it leaves the queue: "My ideas", which
                    // follows the queue, finds it sent at once.
                    records.record(posted)
                    removeIdea(key: idea.key)
                    Feedzzie.emit(.ideaSubmitted(ideaID: posted.idea.id))
                    board?.didResend(posted)
                case .createdUnread:
                    // The server took it but its answer does not read: it is
                    // not "Not sent", and sending it again changes nothing.
                    removeIdea(key: idea.key)
                case .refused:
                    markRejected(key: idea.key)
                case .stop:
                    return
                }
            }
        }
    }

    /// Counts a vote of `ideaID` the server took outside a board, keeping the
    /// last 100.
    private func noteTakenOutsideBoard(_ ideaID: String) {
        votesTakenSoFar += 1
        votesTakenOutsideBoard.append((votesTakenSoFar, ideaID))
        if votesTakenOutsideBoard.count > Self.maxVotes {
            votesTakenOutsideBoard.removeFirst(votesTakenOutsideBoard.count - Self.maxVotes)
        }
    }

    /// Sends `vote` again: done on the server's agreement, refused on any
    /// other answer, stopped with no answer or a 429.
    static func send(_ vote: FZUnsentVote, using client: FeedzzieAPIClient, anonymousID: String) async -> FZResendOutcome {
        do {
            if vote.voted {
                _ = try await client.vote(ideaId: vote.ideaID, anonymousId: anonymousID, email: nil)
            } else {
                try await client.unvote(ideaId: vote.ideaID, anonymousId: anonymousID)
            }
        } catch let error as FeedzzieError {
            switch error {
            case .conflict where vote.voted, .notFound where !vote.voted:
                break
            case .rateLimited, .network, .server:
                return .stop
            default:
                return .refused
            }
        } catch {
            return .stop
        }
        Feedzzie.emit(vote.voted ? .voted(ideaID: vote.ideaID) : .unvoted(ideaID: vote.ideaID))
        return .done
    }

    private enum IdeaOutcome {
        case success(PostedIdea)
        /// A 2xx whose body does not read.
        case createdUnread
        case refused
        case stop
    }

    private static func send(_ idea: FZUnsentIdea, using client: FeedzzieAPIClient, anonymousID: String) async -> IdeaOutcome {
        do {
            let posted = try await client.postIdea(
                title: idea.title,
                description: idea.description,
                anonymousId: anonymousID,
                email: idea.email,
                idempotencyKey: idea.key
            )
            return .success(posted)
        } catch let error as FeedzzieError {
            switch error {
            case .rateLimited: return .stop
            case .decoding: return .createdUnread
            default: return error.keepsIdeaToSendAgain ? .stop : .refused
            }
        } catch {
            return .stop
        }
    }

    // MARK: - Storage

    /// Forgets the entries past their ``lifetime``.
    private func dropExpired() {
        let cutoff = now().addingTimeInterval(-Self.lifetime)
        let keptVotes = votes.filter { $0.savedAt > cutoff }
        if keptVotes.count != votes.count {
            votes = keptVotes
            writeVotes()
        }
        let keptIdeas = ideas.filter { $0.savedAt > cutoff }
        if keptIdeas.count != ideas.count {
            ideas = keptIdeas
            writeIdeas()
        }
    }

    private func writeVotes() {
        votesCopy.write()
    }

    private func writeIdeas() {
        ideasCopy.write()
    }
}

extension FeedzzieError {
    /// Whether a write that failed with this got no answer: its connection
    /// failed or the server answered a 5xx, so it may or may not have arrived.
    /// A cancelled request is not one; callers check `Task.isCancelled`.
    var isNoAnswer: Bool {
        switch self {
        case .network, .server: true
        default: false
        }
    }

    /// Whether an idea whose request failed with this waits on the device,
    /// with its `Idempotency-Key`, to be sent again: it got no answer, or a
    /// 409, the server still writing an earlier request with that key, which
    /// may yet store it.
    var keepsIdeaToSendAgain: Bool {
        if case .conflict = self { return true }
        return isNoAnswer
    }
}
