import Foundation

/// Drives ``Feedzzie/RoadmapView``: loads ideas and groups them by ``IdeaStatus``
/// into ordered roadmap columns (open → under consideration → in progress →
/// shipped).
///
/// There is **no dedicated roadmap endpoint** in `/api/widget/*` (see spec
/// §3.10); the board is built client-side by fetching `GET /api/widget/ideas`
/// (a single large page) and bucketing the result by `status`.
///
/// Like ``FeedbackListVM``, this view model is `@MainActor`-isolated, reaches the
/// network through the ``FeedzzieAPIClient`` actor, and never throws — every
/// failure is surfaced into ``errorMessage`` so the View stays error-free. It
/// exposes the same `internal init(client:anonymousID:)` test seam.
///
/// > Note: This is an `ObservableObject` (the UI-driving state is `@Published`),
/// > so it works from the iOS 16 / macOS 13 floor the package targets.
@available(iOS 16, macOS 13, *)
@MainActor
public final class RoadmapVM: ObservableObject {

    // MARK: - Column model

    /// One roadmap column: a roadmap ``IdeaStatus`` plus the ideas in that status,
    /// in the server's order (most-voted first). `Identifiable` by status so
    /// `ForEach` is stable across reloads.
    public struct Column: Identifiable, Sendable, Equatable {
        public let status: IdeaStatus
        public let ideas: [Idea]

        public var id: String { status.rawValue }

        public init(status: IdeaStatus, ideas: [Idea]) {
            self.status = status
            self.ideas = ideas
        }
    }

    /// The statuses that make up the roadmap board, **in display order**:
    /// `open → under_consideration → in_progress → shipped`.
    ///
    /// `closed`, `unlikely_to_build`, and any future ``IdeaStatus/unknown(_:)``
    /// are intentionally **excluded** — the roadmap is a forward-looking "what
    /// we're building" board, and terminal/declined statuses would only add
    /// noise. ``IdeaStatus/planned`` gets no column either; planned ideas show
    /// under the board's "Planned" tab. Ideas in those statuses are dropped
    /// from the board (they still appear in ``Feedzzie/FeedbackListView`` with
    /// their badge).
    public static let columnOrder: [IdeaStatus] = [
        .open,
        .underConsideration,
        .inProgress,
        .shipped,
    ]

    // MARK: - Observable state

    /// The roadmap columns, always in ``columnOrder``. Empty columns are kept so
    /// the board shape is stable; ``isEmpty`` reports whether *any* idea landed
    /// on the board.
    @Published public private(set) var columns: [Column] = []

    /// `true` during the (single) load (used to show a full-screen spinner).
    @Published public private(set) var isLoading = false

    /// User-facing error message for the most recent failure, or `nil`.
    @Published public var errorMessage: String?

    /// `true` when the load has completed and no idea fell into any roadmap
    /// column (the board is empty). `false` while loading or when populated.
    public var isEmpty: Bool {
        !isLoading && columns.allSatisfy { $0.ideas.isEmpty }
    }

    // MARK: - Configuration

    /// Page size used for the single `GET /api/widget/ideas` request. The roadmap
    /// is not paginated, so this should be large enough to cover the board
    /// (server max is 100).
    private let perPage: Int

    /// Holds back a pull to refresh while the board loaded successfully less
    /// than ``FZRefreshCooldown/interval`` ago (``refresh()``): the roadmap's
    /// own, apart from the feedback board's.
    private var refreshCooldown = FZRefreshCooldown()

    /// - Parameter perPage: items to fetch in the single ideas request (default
    ///   100, the server maximum). The roadmap is not paginated.
    public init(perPage: Int = 100) {
        self.perPage = perPage
    }

    // MARK: - Testability seam (internal only — not part of the public API)

    private var _injectedClient: FeedzzieAPIClient?
    private var _injectedAnonymousID: String?

    /// **Test-only init** — injects a pre-configured `FeedzzieAPIClient` (and an
    /// anonymous id, for symmetry with ``FeedbackListVM``) so the VM can be
    /// exercised without a live `Feedzzie.runtime`, and `now`, the clock of
    /// the pull to refresh's wait (``FZRefreshCooldown``). The public
    /// ``init(perPage:)`` is unchanged; this seam is `internal`.
    internal init(
        client: FeedzzieAPIClient,
        anonymousID: String,
        now: (() -> ContinuousClock.Instant)? = nil,
        perPage: Int = 100
    ) {
        self.perPage = perPage
        self._injectedClient = client
        self._injectedAnonymousID = anonymousID
        if let now {
            self.refreshCooldown = FZRefreshCooldown(now: now)
        }
    }

    /// Resolves the client to use: injected (tests) or from the live runtime.
    private func resolveClient() throws -> FeedzzieAPIClient {
        if let client = _injectedClient {
            return client
        }
        return try Feedzzie.requireRuntime().client
    }

    // MARK: - Loading

    /// Loads (or reloads) the board: fetches one page of ideas and regroups them
    /// into ``columns``. Safe to call from `.task`; the roadmap's pull to
    /// refresh calls ``refresh()``.
    public func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let client = try resolveClient()
            let response = try await client.ideas(page: 1, perPage: perPage)
            refreshCooldown.recordSuccess()
            columns = Self.group(response.ideas)
        } catch {
            refreshCooldown.recordFailure()
            columns = []
            errorMessage = Self.message(for: error)
        }
    }

    /// The roadmap's pull to refresh: ``load()``, unless the board loaded
    /// successfully less than ``FZRefreshCooldown/interval`` ago. Then it
    /// sends nothing and changes nothing, so the columns stay as they are and
    /// the pull ends at once. A load that failed does not count: the pull
    /// after it is sent.
    func refresh() async {
        guard refreshCooldown.allowsRefresh else { return }
        await load()
    }

    // MARK: - Grouping

    /// Buckets `ideas` into the roadmap ``columnOrder``.
    ///
    /// - Produces exactly one ``Column`` per status in ``columnOrder`` (in that
    ///   order), even if a column is empty.
    /// - Statuses outside ``columnOrder`` (`closed`, `unlikely_to_build`,
    ///   `unknown`) are dropped.
    /// - Within a column the **input order is preserved** (the backend returns
    ///   ideas most-voted first), so ordering is stable across reloads.
    static func group(_ ideas: [Idea]) -> [Column] {
        var buckets: [String: [Idea]] = [:]
        for idea in ideas where columnOrder.contains(idea.status) {
            buckets[idea.status.rawValue, default: []].append(idea)
        }
        return columnOrder.map { status in
            Column(status: status, ideas: buckets[status.rawValue] ?? [])
        }
    }

    // MARK: - Helpers

    /// Maps any error into a user-facing string (mirrors ``FeedbackListVM``).
    private static func message(for error: Error) -> String {
        if let feedzzie = error as? FeedzzieError {
            return feedzzie.errorDescription ?? FZStrings.string("feedzzie.error.generic")
        }
        if let config = error as? Feedzzie.ConfigurationError {
            return config.errorDescription ?? FZStrings.string("feedzzie.error.notConfigured")
        }
        return (error as NSError).localizedDescription
    }
}
