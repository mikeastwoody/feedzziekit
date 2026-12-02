import Foundation

/// Drives ``Feedzzie/IdeaDetailView``: loads an idea's paginated comments and
/// posts new comments (top-level or threaded replies), honouring the
/// `pending` moderation flag.
///
/// Like ``FeedbackListVM`` it is `@MainActor`-isolated, reaches the network
/// through the ``FeedzzieAPIClient`` actor, and never throws — failures land in
/// ``errorMessage``. Comments arrive flat from the API; ``threadedComments``
/// arranges them into top-level comments each followed by its direct replies
/// (one level of nesting, matching the backend's single `parent_id`).
///
/// > Note: An `ObservableObject` (UI-driving state is `@Published`); iOS 16 / macOS 13.
@available(iOS 16, macOS 13, *)
@MainActor
public final class IdeaDetailVM: ObservableObject {
    /// The idea this detail screen is about.
    public let idea: Idea

    // MARK: - Observable state

    /// Loaded comments in server order (flat). Use ``threadedComments`` for display.
    @Published public private(set) var comments: [Comment] = []

    /// `true` during the initial comments load (full-section spinner).
    @Published public private(set) var isLoadingInitial = false

    /// `true` while a `loadMore()` page request is in flight.
    @Published public private(set) var isLoadingMore = false

    /// `true` while a comment is being posted.
    @Published public private(set) var isPosting = false

    /// Whether more comment pages remain.
    @Published public private(set) var hasMore = false

    /// User-facing error message, or `nil`.
    @Published public var errorMessage: String?

    /// Set to a localized notice when a posted comment is awaiting moderation.
    /// The view shows it, then the user can dismiss it.
    @Published public var pendingNotice: String?

    /// The comment currently being replied to, or `nil` for a top-level comment.
    @Published public private(set) var replyingTo: Comment?

    /// Whether the current user is subscribed to this idea's ship notification.
    /// Seeded from ``Idea/subscribed`` (defaulting to `false`) and flipped
    /// optimistically by ``toggleSubscribe()``.
    @Published private(set) var subscribed: Bool

    /// `true` while a subscribe/unsubscribe round-trip is in flight (so the bell
    /// control can disable itself and ignore double taps).
    @Published private(set) var isTogglingSubscribe = false

    // MARK: - Pagination bookkeeping

    private let perPage: Int
    private var nextPage = 1

    /// - Parameters:
    ///   - idea: the idea whose detail/comments to show.
    ///   - perPage: page size for the comments list (default 20).
    public init(idea: Idea, perPage: Int = 20) {
        self.idea = idea
        self.perPage = perPage
        self.subscribed = idea.subscribed ?? false
    }

    // MARK: - Testability seam (internal only — not part of the public API)

    /// The injected client + anonymous id used by the test seam init (mirrors
    /// ``FeedbackListVM``). Non-nil only when created via the test init.
    private var _injectedClient: FeedzzieAPIClient?
    private var _injectedAnonymousID: String?
    /// Injected local store (tests). Non-nil only when created via the test init.
    private var _injectedStore: SubscriptionStore?

    /// **Test-only init** — injects a client + anonymous id (and optionally a
    /// local store) so ``toggleSubscribe()`` can be exercised without a live
    /// `Feedzzie.runtime`. The public ``init(idea:perPage:)`` is unchanged.
    internal init(
        idea: Idea,
        client: FeedzzieAPIClient,
        anonymousID: String,
        store: SubscriptionStore? = nil,
        perPage: Int = 20
    ) {
        self.idea = idea
        self.perPage = perPage
        self.subscribed = idea.subscribed ?? false
        self._injectedClient = client
        self._injectedAnonymousID = anonymousID
        self._injectedStore = store
    }

    /// Resolves the client to use: injected (tests) or from the live runtime.
    private func resolveClient() throws -> (client: FeedzzieAPIClient, anonymousID: String) {
        if let client = _injectedClient, let anonID = _injectedAnonymousID {
            return (client, anonID)
        }
        let runtime = try Feedzzie.requireRuntime()
        return (runtime.client, runtime.anonymousID)
    }

    /// Resolves the local subscription store: injected (tests) or from the live
    /// runtime. `nil` when neither is available (store updates then no-op).
    private func resolveStore() -> SubscriptionStore? {
        _injectedStore ?? Feedzzie.runtime?.store
    }

    // MARK: - Display

    /// Comments arranged for display: each top-level comment (no `parentId`)
    /// followed immediately by its direct replies, both in load order. Replies
    /// whose parent isn't loaded are appended at the end so nothing is lost.
    public var threadedComments: [ThreadedComment] {
        var result: [ThreadedComment] = []
        let topLevel = comments.filter { $0.parentId == nil }
        var repliesByParent: [String: [Comment]] = [:]
        for comment in comments where comment.parentId != nil {
            repliesByParent[comment.parentId!, default: []].append(comment)
        }
        var placedReplyIDs: Set<String> = []
        for parent in topLevel {
            result.append(ThreadedComment(comment: parent, isReply: false))
            for reply in repliesByParent[parent.id] ?? [] {
                result.append(ThreadedComment(comment: reply, isReply: true))
                placedReplyIDs.insert(reply.id)
            }
        }
        // Orphan replies (parent not on this page): show them flat so they're visible.
        for comment in comments where comment.parentId != nil && !placedReplyIDs.contains(comment.id) {
            result.append(ThreadedComment(comment: comment, isReply: true))
        }
        return result
    }

    // MARK: - Loading

    /// Loads (or reloads) the first page of comments.
    public func loadInitial() async {
        guard Feedzzie.config.commentSection == .show else { return }
        guard !isLoadingInitial else { return }
        isLoadingInitial = true
        errorMessage = nil
        defer { isLoadingInitial = false }

        do {
            let runtime = try Feedzzie.requireRuntime()
            let response = try await runtime.client.comments(
                ideaId: idea.id,
                page: 1,
                perPage: perPage
            )
            comments = response.comments
            nextPage = 2
            hasMore = response.pagination?.hasMore ?? false
        } catch {
            comments = []
            hasMore = false
            errorMessage = Self.message(for: error)
        }
    }

    /// Appends the next page of comments if more remain.
    public func loadMore() async {
        guard hasMore, !isLoadingMore, !isLoadingInitial else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }

        do {
            let runtime = try Feedzzie.requireRuntime()
            let response = try await runtime.client.comments(
                ideaId: idea.id,
                page: nextPage,
                perPage: perPage
            )
            let known = Set(comments.map(\.id))
            comments.append(contentsOf: response.comments.filter { !known.contains($0.id) })
            nextPage += 1
            hasMore = response.pagination?.hasMore ?? false
        } catch {
            errorMessage = Self.message(for: error)
        }
    }

    /// Whether `comment` is near the end of the list and should trigger a load.
    public func shouldLoadMore(after comment: Comment) -> Bool {
        guard hasMore, let index = comments.firstIndex(of: comment) else { return false }
        return index >= comments.count - 3
    }

    // MARK: - Reply state

    /// Begins a threaded reply to `comment`.
    public func startReply(to comment: Comment) {
        replyingTo = comment
    }

    /// Cancels the in-progress reply (back to a top-level comment).
    public func cancelReply() {
        replyingTo = nil
    }

    // MARK: - Voting

    /// Votes on the idea through `board`, as its row does
    /// (``FeedbackListVM/toggleVote(_:)``). A subscribe that the vote brings
    /// (``FeedzzieConfig/autoSubscribeOnVote``) turns the bell on, as
    /// ``toggleSubscribe()`` would.
    func toggleVote(on board: FeedbackListVM) async {
        let wasSubscribed = board.isSubscribed(idea)
        await board.toggleVote(idea)
        guard !wasSubscribed, board.isSubscribed(idea) else { return }
        subscribed = true
        markStore(subscribed: true)
    }

    // MARK: - Subscriptions ("notify me when it ships")

    /// Whether the detail screen offers the "notify me when it ships" bell —
    /// only while the closed loop is switched on (``FeedzzieConfig/closedLoop``).
    var showsSubscribeControl: Bool { Feedzzie.isClosedLoopEnabled }

    /// Toggles the ship-notification subscription for this idea, optimistically.
    ///
    /// Flips ``subscribed`` immediately (so the bell reacts instantly), then
    /// calls the network:
    /// - **success:** the flip is reconciled to the server's returned flag and
    ///   ``Feedzzie/ClosedLoopEvent/subscribed(ideaID:)`` /
    ///   ``Feedzzie/ClosedLoopEvent/unsubscribed(ideaID:)`` is emitted to
    ///   ``Feedzzie/onClosedLoopEvent``;
    /// - **failure:** the flip rolls back to its previous value and
    ///   ``errorMessage`` is set (mirrors ``FeedbackListVM/toggleVote(_:)``).
    ///
    /// A no-op while a previous toggle is still in flight.
    func toggleSubscribe() async {
        await toggleSubscribe(on: nil)
    }

    /// Toggles the subscription as ``toggleSubscribe()`` does, and records the
    /// state the server confirms on `board`, the board this detail votes
    /// through, so a vote that subscribes
    /// (``FeedzzieConfig/autoSubscribeOnVote``) skips an idea already followed.
    func toggleSubscribe(on board: FeedbackListVM?) async {
        guard !isTogglingSubscribe else { return }
        let previous = subscribed
        let target = !previous

        isTogglingSubscribe = true
        subscribed = target // optimistic
        // Mirror the flip into the local store so the in-app updates badge
        // (``Feedzzie/pendingUpdates()``) reflects this follow immediately.
        markStore(subscribed: target)
        defer { isTogglingSubscribe = false }

        do {
            let (client, anonID) = try resolveClient()
            let confirmed = target
                ? try await client.subscribe(ideaId: idea.id, anonymousId: anonID)
                : try await client.unsubscribe(ideaId: idea.id, anonymousId: anonID)
            subscribed = confirmed
            markStore(subscribed: confirmed)
            board?.recordSubscribed(confirmed, for: idea)
            Feedzzie.emit(confirmed ? .subscribed(ideaID: idea.id) : .unsubscribed(ideaID: idea.id))
        } catch {
            subscribed = previous // rollback
            markStore(subscribed: previous) // keep the store consistent with the UI
            errorMessage = Self.message(for: error)
        }
    }

    /// Records the current follow state for this idea in the local store.
    private func markStore(subscribed: Bool) {
        guard let store = resolveStore() else { return }
        if subscribed {
            store.markSubscribed(idea.id)
        } else {
            store.markUnsubscribed(idea.id)
        }
    }

    // MARK: - Posting

    /// Posts `content` as a comment (a reply if ``replyingTo`` is set).
    ///
    /// On success:
    /// - if the server returns `pending: false`, the new comment is inserted so
    ///   the user sees it immediately;
    /// - if `pending: true`, the comment is **not** inserted (it isn't approved
    ///   yet) and ``pendingNotice`` is set so the UI can explain the wait.
    ///
    /// - Returns: `true` if the post succeeded (whether or not it's pending).
    @discardableResult
    public func postComment(_ content: String) async -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = FZStrings.string("feedzzie.error.commentRequired")
            return false
        }

        guard !isPosting else { return false }
        isPosting = true
        errorMessage = nil
        pendingNotice = nil
        defer { isPosting = false }

        let parentId = replyingTo?.id

        do {
            let runtime = try Feedzzie.requireRuntime()
            let posted = try await runtime.client.postComment(
                ideaId: idea.id,
                content: trimmed,
                parentId: parentId,
                anonymousId: runtime.anonymousID
            )

            if posted.pending {
                // Awaiting moderation: do NOT insert into the approved list.
                pendingNotice = FZStrings.string("feedzzie.comments.pending")
            } else if !comments.contains(where: { $0.id == posted.comment.id }) {
                comments.append(posted.comment)
            }
            replyingTo = nil
            Feedzzie.emit(.commentPosted(ideaID: idea.id))
            return true
        } catch {
            errorMessage = Self.message(for: error)
            return false
        }
    }

    // MARK: - Helpers

    /// Maps any error into a user-facing string (mirrors ``FeedbackListVM``).
    private static func message(for error: Error) -> String {
        if let feedzzie = error as? FeedzzieError {
            return feedzzie.errorDescription ?? FZStrings.string("feedzzie.error.generic")
        }
        if error is Feedzzie.ConfigurationError {
            return FZStrings.string("feedzzie.error.notConfigured")
        }
        return (error as NSError).localizedDescription
    }
}

/// A comment plus a flag for whether it should be rendered as an indented reply.
///
/// `id` combines the comment id with the role so `ForEach` stays stable even if
/// the same comment somehow appears in both positions.
@available(iOS 16, macOS 13, *)
public struct ThreadedComment: Identifiable, Hashable, Sendable {
    public let comment: Comment
    public let isReply: Bool

    public var id: String { "\(comment.id)#\(isReply ? "reply" : "root")" }
}
