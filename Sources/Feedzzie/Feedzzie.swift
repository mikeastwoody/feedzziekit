import Foundation

/// The public entry point of the Feedzzie SDK.
///
/// ```swift
/// import Feedzzie
///
/// try Feedzzie.configure(apiKey: "fz_pub_xxx", environment: .production)
/// Feedzzie.theme.primaryColor = .init(light: .blue, dark: .teal)
/// Feedzzie.config.emailField = .optional
/// ```
///
/// The SPM module and this entry type share the name `Feedzzie`, so
/// consumers write `import Feedzzie` then `Feedzzie.configure(...)`.
/// UI views are nested on this type (``FeedbackListView``) and read ``theme``,
/// ``config`` and the internal runtime exposed here.
///
/// All members are `@MainActor`-isolated because `theme`/`config` wrap SwiftUI
/// types and are mutated from the UI.
@MainActor
public enum Feedzzie {
    /// Which backend the SDK talks to.
    ///
    /// Named `APIEnvironment` (not `Environment`) so that nested SwiftUI views
    /// inside this namespace can use the bare `@Environment(...)` property
    /// wrapper without it resolving to this enum.
    public enum APIEnvironment: Sendable {
        /// Production: `https://feedzzie.com`, with Feedzzie's second hostname,
        /// `https://feedzzie.tryhazlo.app`, as its fallback
        /// (``FallbackHost/automatic``).
        case production
        /// A custom base URL (dev/staging/self-hosted), with no fallback
        /// unless you pass one (``FallbackHost/custom(_:)``).
        case custom(URL)

        var baseURL: URL {
            switch self {
            case .production:
                // Safe: literal is a valid URL.
                return URL(string: "https://feedzzie.com")!
            case .custom(let url):
                return url
            }
        }

        /// The second hostname of the production service,
        /// `feedzzie.tryhazlo.app`: another Cloudflare zone of the same
        /// account, routed to the same server, for when `feedzzie.com` cannot
        /// be reached (Spanish ISPs block its addresses during LaLiga
        /// matches). ``FallbackHost/automatic`` gives it to `.production`, so
        /// a read to `feedzzie.com` in an unknown state waits
        /// ``HostFailover/unknownPrimaryTimeout`` before moving here.
        static let productionFallbackURL: URL? = URL(string: "https://feedzzie.tryhazlo.app")

        /// The fallback base URL `fallback` gives this environment, or `nil`
        /// for none.
        func fallbackURL(_ fallback: FallbackHost) -> URL? {
            switch fallback {
            case .automatic:
                switch self {
                case .production: return Self.productionFallbackURL
                case .custom: return nil
                }
            case .disabled:
                return nil
            case .custom(let url):
                return url
            }
        }
    }

    /// The second host the SDK tries when it cannot connect to the
    /// environment's own, such as when an ISP blocks its addresses.
    ///
    /// The SDK moves a request there only when the connection fails (a
    /// timeout, a refused connection, a name that does not resolve, a TLS
    /// handshake cut short), never on an HTTP response or without network,
    /// and stays there: a read tests the first host again every 10 minutes,
    /// and writes do not test it.
    /// Pass it to ``Feedzzie/configure(apiKey:environment:fallback:)``.
    /// ``Feedzzie/isBoardReachable(apiKey:environment:session:)`` always uses
    /// the environment's own (``automatic``), never the one passed to
    /// `configure`.
    public enum FallbackHost: Sendable, Equatable {
        /// What the environment carries: Feedzzie's second hostname for
        /// ``APIEnvironment/production``, none for
        /// ``APIEnvironment/custom(_:)``. The default.
        case automatic
        /// No fallback: every request goes to the environment's host only.
        case disabled
        /// This base URL, which must serve the same API as the environment's.
        case custom(URL)
    }

    /// Thrown by ``configure(apiKey:environment:)`` for invalid input.
    public enum ConfigurationError: Error, LocalizedError, Equatable {
        /// The provided key did not start with the required `fz_pub_` prefix.
        case invalidKeyPrefix
        /// The SDK was used before ``configure(apiKey:environment:)`` ran.
        case notConfigured

        public var errorDescription: String? {
            switch self {
            case .invalidKeyPrefix:
                return "Feedzzie API key must be a public key starting with \"fz_pub_\". "
                    + "Never embed a secret \"fz_live_\" key in a client app."
            case .notConfigured:
                return "Feedzzie.configure(apiKey:environment:) must be called before using the SDK."
            }
        }
    }

    // MARK: - Public configuration surface

    /// Theming (primary color, light/dark). Mutate freely; the UI reads it live.
    public static var theme = FeedzzieTheme()

    /// Behavioural config (email policy, undo vote, badge/comment visibility).
    public static var config = FeedzzieConfig()

    /// Whether the closed loop (subscribe bells, updates badge, changelog feed
    /// and the `/subscriptions/batch` + `/changelog` calls behind them) is
    /// switched on.
    /// See ``FeedzzieConfig/closedLoop``.
    static var isClosedLoopEnabled: Bool { config.closedLoop == .show }

    // MARK: - Analytics events

    /// A discrete, privacy-safe user action inside the Feedzzie UI, delivered to
    /// ``onEvent`` so you can forward it to your own analytics pipeline.
    ///
    /// Events carry only the affected idea's id (never the anonymous user id,
    /// email, or free-text content) so nothing sensitive leaves the SDK.
    public enum Event: Sendable, Equatable {
        /// The ``FeedbackListView`` appeared.
        case feedbackListOpened
        /// The ``RoadmapView`` appeared.
        case roadmapOpened
        /// The ``IdeaDetailView`` appeared for the idea with `ideaID`.
        case ideaDetailOpened(ideaID: String)
        /// A new idea was created successfully.
        case ideaSubmitted(ideaID: String)
        /// The user cast (or reconciled) a vote on `ideaID`.
        case voted(ideaID: String)
        /// The user removed (or reconciled) their vote on `ideaID`.
        case unvoted(ideaID: String)
        /// The user posted a comment on `ideaID`.
        case commentPosted(ideaID: String)
    }

    /// What the closed loop announces, apart from ``Event`` while the loop stays
    /// internal: a public enum cannot keep an internal case.
    enum ClosedLoopEvent: Sendable, Equatable {
        /// The user subscribed to ship notifications for `ideaID` (via the detail
        /// bell, ``subscribe(ideaID:)``, or `autoSubscribeOnVote`).
        case subscribed(ideaID: String)
        /// The user unsubscribed from ship notifications for `ideaID`.
        case unsubscribed(ideaID: String)
        /// The ``ChangelogView`` ("What's New") appeared.
        case changelogOpened
    }

    /// Optional analytics hook. Set it once (typically alongside
    /// ``configure(apiKey:environment:)``) to observe user actions in the
    /// Feedzzie UI. Called on the main actor, only on **success** (never on an
    /// optimistic rollback):
    ///
    /// ```swift
    /// Feedzzie.onEvent = { event in
    ///     analytics.track(event)
    /// }
    /// ```
    ///
    /// > Note: unlike some competitors, Feedzzie ships event callbacks so you can
    /// > measure engagement (votes, submissions, comments) without wiring up the
    /// > UI yourself. The closure must be `@Sendable`.
    public static var onEvent: (@Sendable (Event) -> Void)?

    /// Delivers `event` to the integrator's ``onEvent`` handler, if any.
    /// Internal — the ViewModels / views call this at the right success points.
    static func emit(_ event: Event) {
        onEvent?(event)
    }

    /// Observes ``ClosedLoopEvent``s, as ``onEvent`` does ``Event``s.
    static var onClosedLoopEvent: (@Sendable (ClosedLoopEvent) -> Void)?

    /// Delivers `event` to ``onClosedLoopEvent``, if any.
    static func emit(_ event: ClosedLoopEvent) {
        onClosedLoopEvent?(event)
    }

    // MARK: - Configuration

    /// Configures the SDK. Must be called once (typically at app launch) before
    /// presenting any Feedzzie view.
    ///
    /// - Parameters:
    ///   - apiKey: a **public** key (`fz_pub_*`). Secret `fz_live_*` keys are
    ///     rejected — they must never ship in a client binary.
    ///   - environment: `.production` (default) or `.custom(URL)`.
    /// - Throws: ``ConfigurationError/invalidKeyPrefix`` if the key prefix is wrong.
    ///
    /// The environment's own fallback applies (``FallbackHost/automatic``); to
    /// choose it, use ``configure(apiKey:environment:fallback:)``.
    public static func configure(
        apiKey: String,
        environment: APIEnvironment = .production
    ) throws {
        try configure(apiKey: apiKey, environment: environment, fallback: .automatic)
    }

    /// Configures the SDK, as ``configure(apiKey:environment:)`` does, with
    /// the second host it tries when it cannot connect to `environment`'s.
    ///
    /// - Parameters:
    ///   - apiKey: a **public** key (`fz_pub_*`).
    ///   - environment: `.production` (default) or `.custom(URL)`.
    ///   - fallback: ``FallbackHost/automatic`` for the environment's own
    ///     (Feedzzie's second hostname in production, none for a custom URL),
    ///     ``FallbackHost/custom(_:)`` for yours, ``FallbackHost/disabled``
    ///     for none.
    /// - Throws: ``ConfigurationError/invalidKeyPrefix`` if the key prefix is wrong.
    public static func configure(
        apiKey: String,
        environment: APIEnvironment = .production,
        fallback: FallbackHost
    ) throws {
        guard apiKey.hasPrefix("fz_pub_") else {
            throw ConfigurationError.invalidKeyPrefix
        }

        let baseURL = environment.baseURL
        let identity = AnonymousIdentity()
        let client = FeedzzieAPIClient(
            baseURL: baseURL,
            apiKey: apiKey,
            fallbackURL: environment.fallbackURL(fallback)
        )

        runtime = Runtime(
            apiKey: apiKey,
            baseURL: baseURL,
            client: client,
            identity: identity,
            store: SubscriptionStore()
        )

        // Best-effort: fetch `/config` and apply server-derived defaults
        // (branding, primary color) without blocking. Integrator overrides set
        // before *or* after this resolves always win — see
        // `FeedzzieConfig.applyServerDefault` / `FeedzzieTheme.applyServerDefault`.
        // The email field is the integrator's alone: `require_email` changes
        // nothing here (``FeedzzieConfig/emailField``). `require_approval`
        // chooses the board rules the new-idea form shows (``BoardApproval``),
        // `allow_anonymous_votes` and `allow_anonymous_submissions` whether
        // the board offers the vote and the "+" (``BoardAnonymousAccess``), and
        // `require_description` whether the form asks for a description
        // (``BoardDescriptionRequirement``).
        // Once it answers, the votes and ideas that got no answer before are
        // sent again (``UnsentWritesStore``).
        bootstrapTask = bootstrapConfig(
            using: client,
            resending: ConfigResend(unsent: .shared, records: .shared, anonymousID: { identity.currentID() })
        )
    }

    /// What `/config` answering sends again: the writes waiting in `unsent`,
    /// as the person `anonymousID` names, recorded in `records`.
    struct ConfigResend {
        let unsent: UnsentWritesStore
        let records: FZIdeaRecords
        let anonymousID: @MainActor () -> String
    }

    /// Fetches `/config` and applies server defaults on the MainActor. Swallows
    /// fetch errors (best-effort, like ``performIdentify``). Once it answers,
    /// sends again what `resending` holds. Returns the `Task` so tests can
    /// `await` the bootstrap; production code ignores it.
    @discardableResult
    private static func bootstrapConfig(using client: FeedzzieAPIClient, resending: ConfigResend?) -> Task<Void, Never> {
        // The board of this key says nothing yet, whatever an earlier one said.
        BoardApproval.shared.setting = .unknown
        BoardAnonymousAccess.shared.reset()
        BoardDescriptionRequirement.shared.reset()
        return Task {
            guard let widgetConfig = try? await client.config() else { return }
            await MainActor.run {
                config.applyServerDefault(showBranding: widgetConfig.settings.showBranding)
                theme.applyServerDefault(
                    primaryColor: .init(hex: widgetConfig.settings.primaryColor)
                )
                BoardApproval.shared.setting = .answered(
                    requireApproval: widgetConfig.settings.requireApproval
                )
                BoardAnonymousAccess.shared.follow(widgetConfig.settings)
                BoardDescriptionRequirement.shared.follow(widgetConfig.settings)
            }
            // The server answers: send again what got no answer before.
            if let resending {
                await resending.unsent.resend(
                    using: client,
                    anonymousID: resending.anonymousID(),
                    records: resending.records
                )
            }
        }
    }

    /// The in-flight `/config` bootstrap task created by ``configure(apiKey:environment:)``.
    /// **Internal test hook** — `await Feedzzie.bootstrapTask?.value` lets tests
    /// deterministically wait for server defaults to be applied.
    internal static var bootstrapTask: Task<Void, Never>?

    /// **Test-only** — runs the `/config` bootstrap against an injected client
    /// (so a `URLProtocol` mock can drive it) and returns the awaitable task.
    /// Mirrors what ``configure(apiKey:environment:)`` does internally without
    /// requiring the live production host. Sends nothing again unless a test
    /// passes `resending`, its own store in memory.
    @discardableResult
    internal static func bootstrapConfigForTesting(
        using client: FeedzzieAPIClient,
        resending: ConfigResend? = nil
    ) -> Task<Void, Never> {
        let task = bootstrapConfig(using: client, resending: resending)
        bootstrapTask = task
        return task
    }

    // MARK: - Board check

    /// Whether the board of `apiKey` answers now: for a diagnostics screen,
    /// not to decide whether to offer the board.
    ///
    /// > Important: Deprecated since 0.3.4. Show your way into the board
    /// > whenever your app has a public key: when the server does not answer,
    /// > the board shows the ideas it last loaded with a notice and "Try
    /// > again", or says it cannot load them, and votes and new ideas wait on
    /// > the device until it answers. Gating the entry on this hides the board
    /// > during any outage. See README › Offer the board.
    ///
    /// It asks for the board's first idea (`GET /api/widget/ideas`) with a 5 s
    /// timeout. The request carries the public key and the app's bundle id,
    /// never the person's random id, and it needs no
    /// ``configure(apiKey:environment:)``: call it from anywhere, off the main
    /// actor too.
    ///
    /// It is sent again once at most: after a lost connection, after a 5xx, or
    /// after a 429 that asks for 10 s or less. Never after a timeout, which
    /// would land again on a server already slow. When it cannot connect to
    /// the environment's host, it asks the environment's own fallback
    /// (``FallbackHost/automatic``) instead: Feedzzie's second hostname for
    /// `.production`, none for `.custom(URL)`. It does not know the fallback
    /// passed to ``configure(apiKey:environment:fallback:)``: with
    /// `.custom(URL)` and a fallback of your own, it asks your host only.
    ///
    /// - Parameters:
    ///   - apiKey: a **public** key (`fz_pub_*`). Any other answers `false`
    ///     with no request: the board could not open with it, and a secret key
    ///     must not leave the app.
    ///   - environment: `.production` (default) or `.custom(URL)`.
    ///   - session: the session of the request. Default `URLSession.shared`,
    ///     the board's own.
    /// - Returns: `true` when the server answered with the idea list; `false`
    ///   for anything else, such as a key it refuses, a disabled board or no
    ///   connection.
    @available(
        *,
        deprecated,
        message: "Show the way into the board whenever your app has a public key: when the server does not answer, the board shows its saved copy. See README › Offer the board."
    )
    public nonisolated static func isBoardReachable(
        apiKey: String,
        environment: APIEnvironment = .production,
        session: URLSession = .shared
    ) async -> Bool {
        await isBoardReachable(apiKey: apiKey, environment: environment, fallback: .automatic, session: session)
    }

    /// Whether the board of `apiKey` answers, as
    /// ``isBoardReachable(apiKey:environment:session:)`` says, with the second
    /// host it asks when it cannot connect to `environment`'s. Internal: the
    /// public check uses ``FallbackHost/automatic``; tests choose the fallback.
    nonisolated static func isBoardReachable(
        apiKey: String,
        environment: APIEnvironment = .production,
        fallback: FallbackHost,
        session: URLSession = .shared
    ) async -> Bool {
        guard apiKey.hasPrefix("fz_pub_") else { return false }
        let client = FeedzzieAPIClient(
            baseURL: environment.baseURL,
            apiKey: apiKey,
            session: session,
            timeout: 5,
            maxRetries: 1,
            fallbackURL: environment.fallbackURL(fallback)
        )
        do {
            _ = try await client.ideas(page: 1, perPage: 1)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Identity (F2)

    /// Associates the current anonymous id with a user profile via
    /// `POST /api/widget/users/identify`.
    ///
    /// This is an idempotent **sparse merge**: only the non-`nil` parameters are
    /// sent, so calling it repeatedly (or with partial info) never erases fields
    /// set by an earlier call. After this, comments authored by the user can show
    /// their `name`, and the backend can segment by `customID`.
    ///
    /// Fire-and-forget: it returns immediately and performs the request in the
    /// background. If the SDK is not configured, or the request fails, the error
    /// is swallowed (identify is best-effort and never blocks the UI). Use
    /// ``identify(email:name:customID:)`` once you know who the user is.
    ///
    /// - Parameters:
    ///   - email: the user's email, or `nil` to leave it unchanged.
    ///   - name: the user's display name, or `nil` to leave it unchanged.
    ///   - customID: your own stable user id, or `nil` to leave it unchanged.
    public static func identify(
        email: String? = nil,
        name: String? = nil,
        customID: String? = nil
    ) {
        performIdentify(email: email, name: name, customID: customID, paymentPerMonth: nil)
    }

    /// Updates the user's monthly payment (for MRR segmentation) via the same
    /// `identify` upsert. Sparse: only `payment_per_month` is sent, so it never
    /// disturbs the user's email/name/custom id.
    ///
    /// - Parameter payment: e.g. `.monthly(9.99)` → `payment_per_month: 9.99`.
    public static func updateUser(payment: Payment) {
        performIdentify(
            email: nil,
            name: nil,
            customID: nil,
            paymentPerMonth: payment.perMonth
        )
    }

    /// Shared helper: resolves the runtime + anonymous id and fires the identify
    /// request in a detached task. Best-effort; failures are ignored.
    private static func performIdentify(
        email: String?,
        name: String?,
        customID: String?,
        paymentPerMonth: Double?
    ) {
        guard let runtime else { return }
        let anonymousID = runtime.anonymousID
        let client = runtime.client
        Task {
            _ = try? await client.identify(
                anonymousId: anonymousID,
                email: email,
                name: name,
                customId: customID,
                paymentPerMonth: paymentPerMonth
            )
        }
    }

    // MARK: - Subscriptions
    //
    // Internal, with the rest of the closed loop, until the server serves its
    // routes (`/ideas/{id}/subscribe`, `/subscriptions/batch`, `/changelog`).

    /// Subscribes the current anonymous user to `ideaID`'s ship notification
    /// (`POST /api/widget/ideas/{id}/subscribe`).
    ///
    /// Fire-and-forget, mirroring ``identify(email:name:customID:)``: it returns
    /// immediately, performs the request in the background, and on **success**
    /// emits ``ClosedLoopEvent/subscribed(ideaID:)`` to ``onClosedLoopEvent``. If
    /// the SDK is not configured, or the request fails, the error is swallowed
    /// (best-effort).
    ///
    /// Use this when your own UI (outside the Feedzzie views) wants to opt a user
    /// into ship notifications; the ``IdeaDetailView`` bell toggle calls the
    /// view-model path instead so it can reflect the result in its UI.
    static func subscribe(ideaID: String) {
        performSubscribe(ideaID: ideaID, subscribing: true)
    }

    /// Unsubscribes the current anonymous user from `ideaID`'s ship notification
    /// (`DELETE /api/widget/ideas/{id}/subscribe`).
    ///
    /// Fire-and-forget; on success emits ``ClosedLoopEvent/unsubscribed(ideaID:)``
    /// to ``onClosedLoopEvent``.
    static func unsubscribe(ideaID: String) {
        performSubscribe(ideaID: ideaID, subscribing: false)
    }

    /// Shared helper: resolves the runtime + anonymous id and fires the
    /// (un)subscribe request in a task, emitting the matching event on success.
    /// Best-effort; failures are ignored.
    private static func performSubscribe(ideaID: String, subscribing: Bool) {
        guard let runtime else { return }
        let anonymousID = runtime.anonymousID
        let client = runtime.client
        // Optimistically record the local follow state so the closed loop's
        // bell can cross it with the changelog even before the request resolves. The
        // static entry point is fire-and-forget, so (unlike the VM's optimistic
        // toggle) there's no rollback: a rare failed request leaves at worst a
        // stale local flag, which only affects the best-effort updates badge.
        if subscribing {
            runtime.store.markSubscribed(ideaID)
        } else {
            runtime.store.markUnsubscribed(ideaID)
        }
        Task {
            do {
                if subscribing {
                    _ = try await client.subscribe(ideaId: ideaID, anonymousId: anonymousID)
                    emit(.subscribed(ideaID: ideaID))
                } else {
                    _ = try await client.unsubscribe(ideaId: ideaID, anonymousId: anonymousID)
                    emit(.unsubscribed(ideaID: ideaID))
                }
            } catch {
                // Best-effort: swallow (mirrors performIdentify).
            }
        }
    }

    // MARK: - Notifications

    /// How many unread notifications the board's bell shows: each one a
    /// change of an idea the user sent from this device or voted on, an idea
    /// that moved forward (to planned, in progress or shipped), or an idea
    /// they sent that was closed or found unlikely to build. For a badge on
    /// your way into the board. A notification stays unread until the user
    /// taps it, swipes it as read or marks all as read in the board's
    /// "Notifications"; opening that screen marks nothing.
    ///
    /// It asks the server how those ideas stand (`GET /api/widget/ideas?ids=`,
    /// 20 ids a request, the read "My ideas" uses), at most once a minute:
    /// within the minute after a read, the board's included, it answers from
    /// the device with no request. When the read fails it answers the last
    /// number the device knows, and a failure never notifies. Only the
    /// ideas' ids leave the device, and it marks nothing as read.
    ///
    /// ```swift
    /// .task { suggestionsBadge = await Feedzzie.ideaUpdatesCount() }
    /// ```
    ///
    /// - Returns: the number of unread notifications; 0 with no request
    ///   before ``configure(apiKey:environment:)``, or while
    ///   ``FeedzzieConfig/ideaUpdates`` is ``FeedzzieConfig/Visibility/hide``.
    public static func ideaUpdatesCount() async -> Int {
        (try? await pendingUpdates())?.count ?? 0
    }

    /// The unread notifications, newest first: what ``ideaUpdatesCount()``
    /// counts, after the same read.
    ///
    /// The device keeps the last status it knows of each idea the user sent
    /// or voted on, and one notification for each change it found
    /// (``IdeaUpdateStore``); this compares those statuses with what the
    /// server says now (``FZIdeaUpdatesReader``). There is no server route of
    /// the user's own notifications. Internal: the board shows them, and apps
    /// read ``ideaUpdatesCount()``.
    ///
    /// - Returns: `[]` with no request while ``FeedzzieConfig/ideaUpdates``
    ///   is ``FeedzzieConfig/Visibility/hide``.
    /// - Throws: ``ConfigurationError/notConfigured`` if the SDK isn't
    ///   configured. A failed read throws nothing: the notifications stay as
    ///   the device had them.
    static func pendingUpdates() async throws -> [FZIdeaNotification] {
        let runtime = try requireRuntime()
        let reader = runtime.ideaUpdates
        guard reader.isEnabled else { return [] }
        await reader.readFollowed(using: runtime.client)
        return reader.notifications.filter { !$0.isRead }
    }

    /// Marks every notification read, as "Mark all as read" does.
    /// Fire-and-forget; a no-op when the SDK isn't configured or
    /// ``FeedzzieConfig/ideaUpdates`` is ``FeedzzieConfig/Visibility/hide``.
    static func markUpdatesSeen() {
        Task { await markUpdatesSeenAsync() }
    }

    /// Awaitable core of ``markUpdatesSeen()``. **Internal test hook**: it
    /// marks the notifications the device has now read, with no request, and
    /// returns their ids.
    @discardableResult
    internal static func markUpdatesSeenAsync() async -> [String] {
        guard let runtime else { return [] }
        return runtime.ideaUpdates.markAllRead()
    }

    /// The closed loop's filter behind the board's updates bell
    /// (``FeedbackListVM/loadPendingUpdates()``): changelog entries that are
    /// locally followed and not yet seen.
    static func pending(in entries: [Idea], store: SubscriptionStore) -> [Idea] {
        let subscribed = store.subscribedIDs()
        let seen = store.seenShippedIDs()
        return entries.filter { subscribed.contains($0.id) && !seen.contains($0.id) }
    }

    /// Payment descriptor used by ``updateUser(payment:)``. All cases are
    /// normalised to a per-month figure (`payment_per_month`) before being sent,
    /// so you can pass whatever billing cadence your app actually charges.
    ///
    /// > Note: there is no `.lifetime` case yet — the backend only stores a
    /// > single `payment_per_month` field, so a one-off amount has no natural
    /// > monthly equivalent. Adding it needs a dedicated backend field.
    public enum Payment: Sendable, Equatable {
        /// A weekly recurring amount. Normalised as `amount * 52 / 12`.
        case weekly(Double)
        /// A monthly recurring amount, mapped straight to `payment_per_month`.
        case monthly(Double)
        /// A yearly recurring amount. Normalised as `amount / 12`.
        case yearly(Double)

        /// The per-month amount sent to the backend.
        var perMonth: Double {
            switch self {
            case .weekly(let amount): return amount * 52 / 12
            case .monthly(let amount): return amount
            case .yearly(let amount): return amount / 12
            }
        }
    }

    // MARK: - Internal runtime (read by the ViewModels / UI layer)

    /// Live runtime created by ``configure(apiKey:environment:)``.
    static var runtime: Runtime?

    /// Resets the runtime to `nil`. **Test-only** — call in `tearDown` after
    /// injecting a mock runtime so tests cannot bleed state into each other.
    internal static func reset() {
        bootstrapTask?.cancel()
        bootstrapTask = nil
        runtime = nil
        BoardApproval.shared.setting = .unknown
        BoardAnonymousAccess.shared.reset()
        BoardDescriptionRequirement.shared.reset()
    }

    /// Returns the configured runtime or throws ``ConfigurationError/notConfigured``.
    static func requireRuntime() throws -> Runtime {
        guard let runtime else { throw ConfigurationError.notConfigured }
        return runtime
    }

    /// Holds everything the UI layer needs after configuration: the API client,
    /// the anonymous identity, and the local subscription store. Immutable once
    /// created.
    struct Runtime: Sendable {
        let apiKey: String
        let baseURL: URL
        let client: FeedzzieAPIClient
        let identity: AnonymousIdentity
        /// Local, on-device record of followed ideas + seen ships. Powers the
        /// closed loop's bell (there is no server "my subscriptions" route).
        let store: SubscriptionStore
        /// The notifications for ``Feedzzie/ideaUpdatesCount()``, or
        /// `nil` for the one the board uses (``FZIdeaUpdatesReader/shared``);
        /// tests pass their own.
        var updates: FZIdeaUpdatesReader?

        /// The reader of the notifications: ``updates``, or the shared one.
        @MainActor
        var ideaUpdates: FZIdeaUpdatesReader {
            updates ?? .shared
        }

        /// Convenience: the persisted anonymous id (created on first access).
        var anonymousID: String { identity.currentID() }
    }
}
