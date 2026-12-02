import Foundation

/// Drives ``Feedzzie/ChangelogView``: loads the "you asked, we built" feed of
/// shipped ideas from `GET /api/widget/changelog` (each entry carries
/// ``Idea/shippedAt`` + ``Idea/releaseNote``).
///
/// Like ``RoadmapVM``, this view model is `@MainActor`-isolated, reaches the
/// network through the ``FeedzzieAPIClient`` actor, and never throws — every
/// failure is surfaced into ``errorMessage`` so the View stays error-free. It
/// exposes the same `internal init(client:perPage:)` test seam.
///
/// > Note: This is an `ObservableObject` (the UI-driving state is `@Published`),
/// > so it works from the iOS 16 / macOS 13 floor the package targets.
@available(iOS 16, macOS 13, *)
@MainActor
final class ChangelogVM: ObservableObject {

    // MARK: - Observable state

    /// Shipped ideas in server order (newest first per the backend). Each entry
    /// carries ``Idea/shippedAt`` / ``Idea/releaseNote``.
    @Published private(set) var entries: [Idea] = []

    /// `true` during the (single) load (used to show a spinner).
    @Published private(set) var isLoading = false

    /// User-facing error message for the most recent failure, or `nil`.
    @Published var errorMessage: String?

    /// `true` once the load has completed and no shipped idea was returned (the
    /// feed is empty). `false` while loading or when populated.
    var isEmpty: Bool {
        !isLoading && entries.isEmpty
    }

    // MARK: - Configuration

    /// Page size for the single `GET /api/widget/changelog` request (server max
    /// 100). The changelog view loads the first page only.
    private let perPage: Int

    /// - Parameter perPage: items to fetch in the changelog request (default 20).
    init(perPage: Int = 20) {
        self.perPage = perPage
    }

    // MARK: - Testability seam (internal only — not part of the public API)

    private var _injectedClient: FeedzzieAPIClient?

    /// **Test-only init** — injects a pre-configured `FeedzzieAPIClient` so the VM
    /// can be exercised without a live `Feedzzie.runtime`. The public
    /// ``init(perPage:)`` is unchanged; this seam is `internal`.
    internal init(client: FeedzzieAPIClient, perPage: Int = 20) {
        self.perPage = perPage
        self._injectedClient = client
    }

    /// Resolves the client to use: injected (tests) or from the live runtime.
    private func resolveClient() throws -> FeedzzieAPIClient {
        if let client = _injectedClient {
            return client
        }
        return try Feedzzie.requireRuntime().client
    }

    // MARK: - Loading

    /// Loads (or reloads) the shipped-ideas feed. Safe to call from `.task` and
    /// `.refreshable`. A failure clears the list and surfaces ``errorMessage``.
    /// While ``FeedzzieConfig/closedLoop`` is ``FeedzzieConfig/Visibility/hide``
    /// it makes no request and leaves the feed empty.
    func load() async {
        guard Feedzzie.isClosedLoopEnabled else {
            entries = []
            errorMessage = nil
            return
        }
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let client = try resolveClient()
            let response = try await client.changelog(page: 1, perPage: perPage)
            entries = response.entries
        } catch {
            entries = []
            errorMessage = Self.message(for: error)
        }
    }

    // MARK: - Helpers

    /// Maps any error into a user-facing string (mirrors ``RoadmapVM``).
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
