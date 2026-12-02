import Foundation

/// Actor that performs all networking against the Feedzzie `/api/widget/*` API.
///
/// - Holds an injectable `URLSession` so tests can swap in a `URLProtocol` mock.
/// - Injects the `X-Feedzzie-Key` (+ optional `X-Feedzzie-Bundle-Id`) header,
///   and the SDK's own version (`X-Feedzzie-SDK-Version`, ``FZSDKVersion``).
/// - Decodes the §3 response shapes.
/// - Maps HTTP status codes to ``FeedzzieError``.
/// - Sends a call again **once at most**, whatever the cause: one budget
///   (`maxRetries`, 1 by default) shared by a 429, a 5xx and a lost
///   connection, and never twice for the same cause, so there is no loop:
///   - **429** (the request was not processed): any request, once, when the
///     server asks for 10 s or less (``longestRetryAfterWaited``), after its
///     `Retry-After` plus 0–1 s of jitter. Longer, or with no `Retry-After`,
///     it is not sent again: the call ends in
///     ``FeedzzieError/rateLimited(retryAfter:)``.
///   - **5xx**: only a read, once, after 0.5–1.5 s (or the `Retry-After` of
///     10 s or less plus 0–1 s; a longer one is not waited). A write never:
///     the server may have saved it before failing, and a second one would
///     duplicate it.
///   - **A lost connection** (``isTransient(_:)``, such as the one on coming
///     back from the background): only a read, once, after 0.5–1.5 s. Never
///     after a timeout, which lands again on a server already slow.
/// - Moves a call to the **fallback host** (`fallbackURL`, the second hostname
///   of the same service) when it cannot connect to the primary
///   (``movesToFallback(after:isRead:)``), at once and without spending the
///   budget above: it is another host, not the same request again. None of
///   these moves it: an HTTP response, whatever its status, since the primary
///   answered; no network (`.notConnectedToInternet`), which is not the
///   primary's fault; a lost connection, which was a connection. A write
///   moves only after a failure that proves it was not sent (no connection
///   was made); after a timeout it may have reached the server, so it is not
///   sent again. Once the fallback answers, every client of the
///   process with the same two hosts goes straight to it: a read tests the
///   primary again every 10 minutes, a write never does (``HostFailover``).
///   A call changes host once at most. Its one connection retry (above) goes
///   to the host the call is on and is decided by that host's own failure:
///   after a move, to the fallback, whatever the primary's failure was, when
///   the fallback's failure is one that is sent again (a lost connection, a
///   refused connection, a name that does not resolve; never a timeout).
///   When both fail, the call ends in the primary's error, as it did before
///   the fallback existed. Without a fallback, nothing here applies: every
///   attempt goes to the primary with the call's own timeout.
///
///   **Worst case.** The SDK sends a call at most 3 times: the one move to
///   the other host plus the one retry above. A write is processed by a
///   server once at most: it moves only when it never left, and is sent
///   again only after a 429, which the server did not process. Below the SDK,
///   `URLSession` sends a request again by itself when its connection drops:
///   on 2026-11-05 (FeedzzieKit 0.3.0) a read whose connection was lost went
///   out 6 times for the SDK's 2 attempts. That the extra sends are
///   `URLSession`'s is an inference from that measurement, not something its
///   documentation states; counting them, a read that loses its connection on
///   every attempt can go out 9 times.
///
///   A read is a GET or a POST that only asks (``Endpoint/isRead``): the ideas
///   and their counts, comments, review, vote and subscription states, the
///   changelog. `Retry-After` is read in seconds or as an HTTP date, and no
///   wait is longer than ``maxBackoff``. Other 4xx are never sent again.
///
/// Comments + `identify` endpoints (F2) are intentionally not implemented here,
/// but the private `send`/`request` plumbing is generic so they slot in easily.
actor FeedzzieAPIClient {
    private let baseURL: URL
    /// The second hostname of the same service, tried when `baseURL` cannot
    /// be reached; `nil` for none.
    private let fallbackURL: URL?
    /// What the process knows about `baseURL` as the primary of
    /// `fallbackURL` (shared by every client).
    private let failover: HostFailover
    private let apiKey: String
    private let bundleId: String?
    private let session: URLSession
    private let timeout: TimeInterval
    private let maxRetries: Int
    /// Waits before a call is sent again; tests record the wait instead.
    private let pause: @Sendable (TimeInterval) async throws -> Void

    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    /// Creates a client.
    ///
    /// - Parameters:
    ///   - baseURL: API base, e.g. `https://feedzzie.com`.
    ///   - apiKey: the `fz_pub_*` public key.
    ///   - bundleId: defaults to `Bundle.main.bundleIdentifier`.
    ///   - session: inject a custom session (e.g. with a `URLProtocol` mock) for testing.
    ///   - timeout: per-request timeout in seconds. Default 30.
    ///   - maxRetries: how many times a call may be sent again, whatever the
    ///     cause (a 429, a 5xx, a lost connection), and never twice for the
    ///     same cause. Default 1; 0 sends every call once.
    ///   - fallbackURL: the second hostname of the same service, tried when
    ///     `baseURL` cannot be reached. Default `nil`: no fallback.
    ///   - failover: the shared state of `baseURL` and `fallbackURL`; tests
    ///     inject their own.
    init(
        baseURL: URL,
        apiKey: String,
        bundleId: String? = Bundle.main.bundleIdentifier,
        session: URLSession = .shared,
        timeout: TimeInterval = 30,
        maxRetries: Int = 1,
        fallbackURL: URL? = nil,
        failover: HostFailover = .shared
    ) {
        self.init(
            baseURL: baseURL,
            apiKey: apiKey,
            bundleId: bundleId,
            session: session,
            timeout: timeout,
            maxRetries: maxRetries,
            fallbackURL: fallbackURL,
            failover: failover,
            pause: Self.sleep
        )
    }

    /// The client with its wait before a call is sent again in `pause`
    /// (tests record it instead of waiting).
    init(
        baseURL: URL,
        apiKey: String,
        bundleId: String?,
        session: URLSession,
        timeout: TimeInterval = 30,
        maxRetries: Int = 1,
        fallbackURL: URL? = nil,
        failover: HostFailover = .shared,
        pause: @escaping @Sendable (TimeInterval) async throws -> Void
    ) {
        self.baseURL = baseURL
        self.fallbackURL = fallbackURL
        self.failover = failover
        self.apiKey = apiKey
        self.bundleId = bundleId
        self.session = session
        self.timeout = timeout
        self.maxRetries = maxRetries
        self.pause = pause
        self.decoder = Self.makeDecoder()
        self.encoder = JSONEncoder()
    }

    /// Convenience initialiser taking a `URLSessionConfiguration` (so tests can
    /// register a `URLProtocol` subclass via `configuration.protocolClasses`).
    init(
        baseURL: URL,
        apiKey: String,
        bundleId: String? = Bundle.main.bundleIdentifier,
        configuration: URLSessionConfiguration,
        timeout: TimeInterval = 30,
        maxRetries: Int = 1,
        fallbackURL: URL? = nil,
        failover: HostFailover = .shared
    ) {
        self.init(
            baseURL: baseURL,
            apiKey: apiKey,
            bundleId: bundleId,
            session: URLSession(configuration: configuration),
            timeout: timeout,
            maxRetries: maxRetries,
            fallbackURL: fallbackURL,
            failover: failover
        )
    }

    // MARK: - F1 Endpoints

    /// `GET /api/widget/config` — bootstrap configuration for the project.
    func config() async throws -> WidgetConfig {
        let endpoint = Endpoint(path: "/config", method: .get)
        return try await send(endpoint, as: WidgetConfig.self)
    }

    /// `GET /api/widget/ideas` — paginated list of public, approved ideas.
    ///
    /// - Parameters:
    ///   - page: 1-based page number (default 1).
    ///   - perPage: items per page (default 20, server max 100).
    ///   - status: optional status filter (sent as its raw wire string).
    ///   - sort: the order. ``IdeaSort/recent`` sends `sort=recent`;
    ///     ``IdeaSort/top`` (the default) sends no `sort`, the server's own
    ///     most-voted order.
    func ideas(
        page: Int = 1,
        perPage: Int = 20,
        status: IdeaStatus? = nil,
        sort: IdeaSort = .top
    ) async throws -> IdeasResponse {
        var query: [URLQueryItem] = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "per_page", value: String(perPage)),
        ]
        if let status {
            query.append(URLQueryItem(name: "status", value: status.rawValue))
        }
        if sort != .top {
            query.append(URLQueryItem(name: "sort", value: sort.rawValue))
        }
        let endpoint = Endpoint(path: "/ideas", method: .get, queryItems: query)
        return try await send(endpoint, as: IdeasResponse.self)
    }

    /// `POST /api/widget/ideas` — create an anonymous idea.
    ///
    /// If the project requires email and none is provided, the server returns
    /// 400. ``postIdea(title:description:anonymousId:email:)`` also returns
    /// whether the idea awaits review.
    func createIdea(
        title: String,
        description: String? = nil,
        anonymousId: String,
        email: String? = nil
    ) async throws -> Idea {
        try await postIdea(title: title, description: description, anonymousId: anonymousId, email: email).idea
    }

    /// `POST /api/widget/ideas` — create an anonymous idea, as
    /// ``createIdea(title:description:anonymousId:email:)`` does.
    ///
    /// Every request carries `Idempotency-Key: <idempotencyKey>`: a server
    /// that honours it creates the idea once for every request with that key
    /// and answers the later ones with the same idea, so an idea sent again
    /// after no answer is not stored twice. A server that does not know the
    /// header ignores it.
    ///
    /// - Parameter idempotencyKey: one UUID per draft, the same on every
    ///   attempt to send it. Default: a new one, for a call that is its own
    ///   draft.
    /// - Returns: the created ``Idea`` plus the server's `pending` flag. When
    ///   `pending` is `true` the board reviews each idea before it is public and
    ///   the idea is not in the approved list yet; `nil` when the server does
    ///   not send the flag (older servers).
    func postIdea(
        title: String,
        description: String? = nil,
        anonymousId: String,
        email: String? = nil,
        idempotencyKey: String = UUID().uuidString
    ) async throws -> PostedIdea {
        let payload = CreateIdeaRequest(
            title: title,
            description: description,
            anonymousId: anonymousId,
            email: email
        )
        let endpoint = Endpoint(
            path: "/ideas",
            method: .post,
            body: try encode(payload),
            headers: [Self.idempotencyKeyHeader: idempotencyKey]
        )
        let envelope = try await send(endpoint, as: IdeaEnvelope.self)
        return PostedIdea(idea: envelope.idea, pending: envelope.pending)
    }

    /// The header that makes `POST /api/widget/ideas` idempotent.
    static let idempotencyKeyHeader = "Idempotency-Key"

    /// The board this client reads, for its saved copy
    /// (``BoardCopyStore/fingerprint(apiKey:baseURL:)``): its public key on
    /// its server.
    nonisolated var boardFingerprint: String {
        BoardCopyStore.fingerprint(apiKey: apiKey, baseURL: baseURL)
    }

    /// The most ids one read by id may carry: 20, the server's limit for
    /// `GET /api/widget/ideas?ids=` and `GET /api/widget/ideas/status`, which
    /// answer a 400 past it.
    static let maxIdsPerRead = 20

    /// `GET /api/widget/ideas?ids=` — the ideas among `ideaIds` that are
    /// public on the board, each with the same row as the list (status, votes,
    /// title). Ideas awaiting review, rejected, deleted, private or of another
    /// project are left out, with no error.
    ///
    /// Only the asked ideas come back: a server older than `ids` ignores it
    /// and answers the board's first page, and the ideas on it that nobody
    /// asked about are dropped here. "My ideas" needs a server that reads
    /// `ids` (feedzzie.com's does since 2026-11-03): on an older one, an idea
    /// kept without its title that is not on that page has no title to show
    /// and does not appear. Ids compare without case (the server lowercases
    /// them).
    ///
    /// - Parameter ideaIds: the ideas to ask about, at most
    ///   ``maxIdsPerRead``. Empty → returns `[]` without a request.
    func ideas(ids ideaIds: [String]) async throws -> [Idea] {
        guard !ideaIds.isEmpty else { return [] }
        let endpoint = Endpoint(
            path: "/ideas",
            method: .get,
            queryItems: [
                URLQueryItem(name: "ids", value: ideaIds.joined(separator: ",")),
                URLQueryItem(name: "page", value: "1"),
                URLQueryItem(name: "per_page", value: String(Self.maxIdsPerRead)),
            ]
        )
        let response = try await send(endpoint, as: IdeasResponse.self)
        let asked = Set(ideaIds.map { $0.lowercased() })
        return response.ideas.filter { asked.contains($0.id.lowercased()) }
    }

    /// `GET /api/widget/ideas/status` — how the team's review of ideas this
    /// device sent stands. The response carries no other data of the ideas.
    ///
    /// - Parameter ideaIds: the ideas to ask about, at most 20 (the server's
    ///   limit). Empty → returns `[:]` without a request.
    /// - Returns: a `[ideaId: status]` map, one entry per id asked about.
    func reviewStatus(ideaIds: [String]) async throws -> [String: IdeaReviewStatus] {
        try await reviews(ideaIds: ideaIds).mapValues(\.status)
    }

    /// `GET /api/widget/ideas/status`, with the idea each gone one was merged
    /// into when the server says so (`merged_into`).
    ///
    /// - Parameter ideaIds: the ideas to ask about, at most 20 (the server's
    ///   limit). Empty → returns `[:]` without a request.
    /// - Returns: a `[ideaId: review]` map, one entry per id asked about.
    func reviews(ideaIds: [String]) async throws -> [String: FZIdeaReview] {
        guard !ideaIds.isEmpty else { return [:] }
        let endpoint = Endpoint(
            path: "/ideas/status",
            method: .get,
            queryItems: [URLQueryItem(name: "ids", value: ideaIds.joined(separator: ","))]
        )
        let response = try await send(endpoint, as: IdeaReviewStatusResponse.self)
        return Dictionary(response.ideas.map {
            ($0.id, FZIdeaReview(status: $0.status ?? .pending, mergedInto: $0.mergedInto))
        }) { _, new in new }
    }

    /// `GET /api/widget/votes` — whether this user has voted on an idea.
    ///
    /// `idea_id` goes in the query and the anonymous id in the
    /// ``anonymousIdHeader`` header, never in the URL: the server's request
    /// logs keep the URL with its query, and the anonymous id is what votes
    /// as this user.
    func hasVoted(ideaId: String, anonymousId: String) async throws -> Bool {
        let endpoint = Endpoint(
            path: "/votes",
            method: .get,
            queryItems: [URLQueryItem(name: "idea_id", value: ideaId)],
            headers: [Self.anonymousIdHeader: anonymousId]
        )
        let response = try await send(endpoint, as: HasVotedResponse.self)
        return response.hasVoted
    }

    /// The header that carries the anonymous id of `GET /api/widget/votes`.
    static let anonymousIdHeader = "X-Widget-Anonymous-Id"

    /// `POST /api/widget/votes/batch` — resolve the user's voted state for many
    /// ideas in a single round-trip (replaces the old per-row `GET /votes`).
    ///
    /// - Parameters:
    ///   - ideaIds: the ideas to probe. Empty → returns `[:]` without a request.
    ///   - anonymousId: the caller's persisted anonymous id.
    /// - Returns: a `[ideaId: hasVoted]` map. Only ideas the server recognises
    ///   appear as keys, so a missing id simply means "unknown" (treat as not
    ///   voted). A page is ≤100 ideas so one call usually suffices, but any list
    ///   over the server's 100-id limit is split into ≤100-id chunks and merged.
    func hasVotedBatch(
        ideaIds: [String],
        anonymousId: String
    ) async throws -> [String: Bool] {
        guard !ideaIds.isEmpty else { return [:] }

        var result: [String: Bool] = [:]
        var index = 0
        while index < ideaIds.count {
            let end = min(index + 100, ideaIds.count)
            let payload = HasVotedBatchRequest(
                ideaIds: Array(ideaIds[index..<end]),
                anonymousId: anonymousId
            )
            let endpoint = Endpoint(
                path: "/votes/batch",
                method: .post,
                body: try encode(payload),
                postIsRead: true
            )
            let response = try await send(endpoint, as: HasVotedBatchResponse.self)
            result.merge(response.votes) { _, new in new }
            index = end
        }
        return result
    }

    /// `POST /api/widget/votes` — cast a vote. Throws ``FeedzzieError/conflict(message:)`` (409) if already voted.
    func vote(
        ideaId: String,
        anonymousId: String,
        email: String? = nil
    ) async throws -> Vote {
        let payload = CreateVoteRequest(ideaId: ideaId, anonymousId: anonymousId, email: email)
        let endpoint = Endpoint(
            path: "/votes",
            method: .post,
            body: try encode(payload)
        )
        let envelope = try await send(endpoint, as: VoteEnvelope.self)
        return envelope.vote
    }

    /// `DELETE /api/widget/votes` — remove a vote. Throws ``FeedzzieError/notFound(message:)`` (404) if no vote existed.
    func unvote(ideaId: String, anonymousId: String) async throws {
        let payload = DeleteVoteRequest(ideaId: ideaId, anonymousId: anonymousId)
        let endpoint = Endpoint(
            path: "/votes",
            method: .delete,
            body: try encode(payload)
        )
        try await sendDiscardingBody(endpoint)
    }

    // MARK: - F2 Endpoints

    /// `GET /api/widget/ideas/{id}/comments` — paginated list of **approved**
    /// comments for an idea.
    ///
    /// The response never carries `anonymous_id` (privacy); ``Comment`` has no
    /// such field, so it could not be decoded even if present.
    ///
    /// - Parameters:
    ///   - ideaId: the idea whose comments to fetch.
    ///   - page: 1-based page number (default 1).
    ///   - perPage: items per page (default 20, server max 100).
    func comments(
        ideaId: String,
        page: Int = 1,
        perPage: Int = 20
    ) async throws -> CommentsResponse {
        let endpoint = Endpoint(
            path: "/ideas/\(ideaId)/comments",
            method: .get,
            queryItems: [
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "per_page", value: String(perPage)),
            ]
        )
        return try await send(endpoint, as: CommentsResponse.self)
    }

    /// `POST /api/widget/ideas/{id}/comments` — create a comment (optionally a
    /// reply via `parentId`).
    ///
    /// - Returns: the created ``Comment`` plus a `pending` flag. When `pending`
    ///   is `true` the project moderates comments and the comment is not yet
    ///   visible in the approved list — the caller should surface a "pending
    ///   review" notice rather than inserting it optimistically.
    func postComment(
        ideaId: String,
        content: String,
        parentId: String? = nil,
        anonymousId: String
    ) async throws -> PostedComment {
        let payload = CreateCommentRequest(
            anonymousId: anonymousId,
            content: content,
            parentId: parentId
        )
        let endpoint = Endpoint(
            path: "/ideas/\(ideaId)/comments",
            method: .post,
            body: try encode(payload)
        )
        let envelope = try await send(endpoint, as: PostCommentEnvelope.self)
        return PostedComment(comment: envelope.comment, pending: envelope.pending)
    }

    /// `POST /api/widget/users/identify` — idempotent **sparse merge** of the
    /// user profile.
    ///
    /// Only the fields you pass are sent in the body (plus the required
    /// `anonymous_id`); `nil` arguments are omitted entirely so the server never
    /// nulls out a previously-set value. Calling it repeatedly with overlapping
    /// or partial fields neither duplicates the profile nor erases other fields.
    ///
    /// - Returns: the merged ``WidgetUser``.
    func identify(
        anonymousId: String,
        email: String? = nil,
        name: String? = nil,
        customId: String? = nil,
        paymentPerMonth: Double? = nil
    ) async throws -> WidgetUser {
        let payload = IdentifyRequest(
            anonymousId: anonymousId,
            email: email,
            name: name,
            customId: customId,
            paymentPerMonth: paymentPerMonth
        )
        let endpoint = Endpoint(
            path: "/users/identify",
            method: .post,
            body: try encode(payload)
        )
        let envelope = try await send(endpoint, as: IdentifyEnvelope.self)
        return envelope.user
    }

    // MARK: - Subscriptions ("notify me when it ships")

    /// `POST /api/widget/ideas/{id}/subscribe` — subscribe the anonymous user to
    /// this idea's ship notification.
    ///
    /// - Returns: the server's `subscribed` flag (`true` on success). Mirrors the
    ///   vote endpoints: a snake_case body carrying only `anonymous_id`.
    func subscribe(ideaId: String, anonymousId: String) async throws -> Bool {
        let payload = SubscribeRequest(anonymousId: anonymousId)
        let endpoint = Endpoint(
            path: "/ideas/\(ideaId)/subscribe",
            method: .post,
            body: try encode(payload)
        )
        let response = try await send(endpoint, as: SubscribeResponse.self)
        return response.subscribed
    }

    /// `DELETE /api/widget/ideas/{id}/subscribe` — unsubscribe from the idea's
    /// ship notification.
    ///
    /// - Returns: the server's `subscribed` flag (`false` on success).
    func unsubscribe(ideaId: String, anonymousId: String) async throws -> Bool {
        let payload = SubscribeRequest(anonymousId: anonymousId)
        let endpoint = Endpoint(
            path: "/ideas/\(ideaId)/subscribe",
            method: .delete,
            body: try encode(payload)
        )
        let response = try await send(endpoint, as: SubscribeResponse.self)
        return response.subscribed
    }

    /// `POST /api/widget/subscriptions/batch` — resolve the user's subscribed
    /// state for many ideas in a single round-trip (mirrors ``hasVotedBatch``).
    ///
    /// - Parameters:
    ///   - ideaIds: the ideas to probe. Empty → returns `[:]` without a request.
    ///   - anonymousId: the caller's persisted anonymous id.
    /// - Returns: a `[ideaId: subscribed]` map. Only ideas the server recognises
    ///   appear as keys. Any list over the server's 100-id limit is split into
    ///   ≤100-id chunks and merged.
    func subscribedBatch(
        ideaIds: [String],
        anonymousId: String
    ) async throws -> [String: Bool] {
        guard !ideaIds.isEmpty else { return [:] }

        var result: [String: Bool] = [:]
        var index = 0
        while index < ideaIds.count {
            let end = min(index + 100, ideaIds.count)
            let payload = SubscribedBatchRequest(
                ideaIds: Array(ideaIds[index..<end]),
                anonymousId: anonymousId
            )
            let endpoint = Endpoint(
                path: "/subscriptions/batch",
                method: .post,
                body: try encode(payload),
                postIsRead: true
            )
            let response = try await send(endpoint, as: SubscribedBatchResponse.self)
            result.merge(response.subscriptions) { _, new in new }
            index = end
        }
        return result
    }

    // MARK: - Changelog ("you asked, we built")

    /// `GET /api/widget/changelog` — paginated feed of shipped ideas, each
    /// carrying `shipped_at` + `release_note`.
    ///
    /// - Parameters:
    ///   - page: 1-based page number (default 1).
    ///   - perPage: items per page (default 20, server max 100).
    func changelog(page: Int = 1, perPage: Int = 20) async throws -> ChangelogResponse {
        let endpoint = Endpoint(
            path: "/changelog",
            method: .get,
            queryItems: [
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "per_page", value: String(perPage)),
            ]
        )
        return try await send(endpoint, as: ChangelogResponse.self)
    }

    // MARK: - Core request plumbing

    /// Sends a request and decodes the body as `T`, sending it again once at
    /// most (see the policy above).
    private func send<T: Decodable>(_ endpoint: Endpoint, as type: T.Type) async throws -> T {
        let data = try await performWithRetry(endpoint)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw FeedzzieError.decoding(message: String(describing: error))
        }
    }

    /// Sends a request and discards the (success) body, sending it again once
    /// at most (see the policy above).
    private func sendDiscardingBody(_ endpoint: Endpoint) async throws {
        _ = try await performWithRetry(endpoint)
    }

    /// Performs the request, sent again at most `maxRetries` times and never
    /// twice for the same cause (``retry(afterStatus:retryAfter:isRead:)``,
    /// ``retry(afterConnectionFailure:isRead:)``), and moved once at most to
    /// the other host when one cannot be reached
    /// (``movesToFallback(after:isRead:)``), returning the raw success body.
    /// Throws a mapped ``FeedzzieError`` otherwise.
    private func performWithRetry(_ endpoint: Endpoint) async throws -> Data {
        var retriedCauses: Set<RetryCause> = []
        /// Whether the call may still be sent again for `cause`.
        func mayRetry(_ cause: RetryCause) -> Bool {
            retriedCauses.count < maxRetries && !retriedCauses.contains(cause)
        }
        // A client with a fallback starts on it while the primary is known to
        // be unreachable (for a write, until a read has tested it again); one
        // without never consults the shared state.
        var onFallback = fallbackURL.map {
            failover.state(of: baseURL, fallback: $0, isRead: endpoint.isRead) == .failedOver
        } ?? false
        var hasMovedHost = false
        /// The primary's connection failure in this call, which is the error
        /// the call ends in when the fallback fails too.
        var primaryFailure: Error?
        while true {
            let host = onFallback ? (fallbackURL ?? baseURL) : baseURL
            let request = try endpoint.urlRequest(
                baseURL: host,
                apiKey: apiKey,
                bundleId: bundleId,
                timeout: attemptTimeout(mayMove: !onFallback && !hasMovedHost, isRead: endpoint.isRead)
            )

            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch {
                if let fallbackURL, !hasMovedHost,
                   Self.movesToFallback(after: error, isRead: endpoint.isRead) {
                    hasMovedHost = true
                    if onFallback {
                        // The fallback the process had moved to does not
                        // connect: back to the primary, which is unknown again.
                        failover.forget(baseURL, fallback: fallbackURL)
                    } else {
                        primaryFailure = error
                    }
                    onFallback.toggle()
                    continue
                }
                if let retry = Self.retry(afterConnectionFailure: error, isRead: endpoint.isRead), mayRetry(retry.cause) {
                    retriedCauses.insert(retry.cause)
                    try await pause(retry.delay)
                    continue
                }
                if onFallback, let fallbackURL, Self.isConnectionFailure(error) {
                    // Do not keep later calls on a fallback that does not connect.
                    failover.forget(baseURL, fallback: fallbackURL)
                }
                throw FeedzzieError.network(underlying: (primaryFailure ?? error).localizedDescription)
            }

            guard let http = response as? HTTPURLResponse else {
                throw FeedzzieError.network(underlying: "Non-HTTP response received.")
            }

            // Any HTTP answer says the host is reachable, whatever its status.
            if let fallbackURL {
                if !onFallback {
                    failover.primaryAnswered(baseURL, fallback: fallbackURL)
                } else if primaryFailure != nil {
                    failover.failedOver(baseURL, fallback: fallbackURL)
                }
            }

            // Success — hand the body back to the decoder.
            if (200...299).contains(http.statusCode) {
                return data
            }

            let retryAfter = Self.retryAfterSeconds(from: http)
            let mapped = FeedzzieError.from(
                statusCode: http.statusCode,
                message: Self.parseErrorMessage(from: data),
                retryAfter: retryAfter
            ) ?? .server(statusCode: http.statusCode, message: nil)

            if let retry = Self.retry(afterStatus: http.statusCode, retryAfter: retryAfter, isRead: endpoint.isRead),
               mayRetry(retry.cause) {
                retriedCauses.insert(retry.cause)
                try await pause(retry.delay)
                continue
            }

            throw mapped
        }
    }

    /// The timeout of one attempt: ``HostFailover/unknownPrimaryTimeout`` (or
    /// the call's own, if shorter) for a read sent to a primary that has a
    /// fallback and whose state is unknown, by a call that may still move
    /// (`mayMove`: it is on the primary and has not changed host), so a
    /// blocked host is left soon; the call's own otherwise. A write, or an
    /// attempt that can no longer move, keeps the call's own: a timeout would
    /// not move it to the fallback, so a short one would only fail it sooner.
    func attemptTimeout(mayMove: Bool, isRead: Bool) -> TimeInterval {
        guard let fallbackURL, mayMove, isRead,
              failover.state(of: baseURL, fallback: fallbackURL, isRead: isRead) == .unknown
        else { return timeout }
        return min(timeout, HostFailover.unknownPrimaryTimeout)
    }

    /// Encodes a request payload, mapping failures to a decoding-style error.
    /// Uses the cached `encoder` (one per client, mirroring `decoder`).
    private func encode(_ value: some Encodable) throws -> Data {
        do {
            return try encoder.encode(value)
        } catch {
            throw FeedzzieError.decoding(message: "Failed to encode request body: \(error)")
        }
    }

    // MARK: - Helpers

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        // ISO8601 with fractional seconds, e.g. "2026-06-17T10:00:00.000Z".
        // The closure must stay @Sendable, so it captures nothing: formatters
        // are built inside `parseISO8601(_:)` per call (cheap, thread-safe).
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = parseISO8601(string) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO8601 date: \(string)"
            )
        }
        return decoder
    }

    /// Parses an ISO8601 date string, tolerating both with- and without
    /// fractional seconds. Builds its formatters locally so it captures no
    /// non-`Sendable` state.
    private static func parseISO8601(_ string: String) -> Date? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: string) { return date }

        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }

    /// Extracts the `"error"` field from a `{ "error": "…" }` body, if present.
    private static func parseErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        struct ErrorBody: Decodable { let error: String }
        return try? JSONDecoder().decode(ErrorBody.self, from: data).error
    }

    /// Reads `Retry-After` from a response, in seconds: a number of seconds,
    /// or an HTTP date (`Wed, 28 Oct 2026 10:00:00 GMT`) as the seconds until
    /// then. `nil` when absent or unreadable.
    private static func retryAfterSeconds(from response: HTTPURLResponse) -> TimeInterval? {
        response.value(forHTTPHeaderField: "Retry-After").flatMap { retryAfterSeconds($0) }
    }

    /// `value` of a `Retry-After` header in seconds, as of `now`: a number of
    /// seconds, or an HTTP date as the seconds until then (0 for a date
    /// already past). `nil` when it is neither.
    static func retryAfterSeconds(_ value: String, now: Date = Date()) -> TimeInterval? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if let seconds = TimeInterval(trimmed) { return max(seconds, 0) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: trimmed) else { return nil }
        return max(date.timeIntervalSince(now), 0)
    }

    /// Why a call is sent again: each cause sends it again once at most.
    enum RetryCause: Hashable, Sendable {
        case rateLimited
        case server
        case connection
    }

    /// The longest `Retry-After` the client waits to send a call again: past
    /// it, the call ends in its error and the board says so.
    static let longestRetryAfterWaited: TimeInterval = 10

    /// The longest wait before a call is sent again, whatever `Retry-After`
    /// asks: a hostile or buggy header never hangs a request for minutes.
    static let maxBackoff: TimeInterval = 60

    /// Whether a call answered `status` is sent again, and after how long: a
    /// 429 of any call when `retryAfter` is 10 s or less, after it plus 0–1 s
    /// of jitter; a 5xx of a read, after 0.5–1.5 s, or after its `retryAfter`
    /// of 10 s or less plus 0–1 s. `nil` otherwise: a 429 or 5xx asking for
    /// longer or (a 429) saying nothing, a 5xx of a write, any other status.
    static func retry(
        afterStatus status: Int,
        retryAfter: TimeInterval?,
        isRead: Bool
    ) -> (cause: RetryCause, delay: TimeInterval)? {
        switch status {
        case 429:
            guard let retryAfter, retryAfter <= longestRetryAfterWaited else { return nil }
            return (.rateLimited, min(retryAfter + .random(in: 0...1), maxBackoff))
        case 500...599:
            guard isRead else { return nil }
            guard let retryAfter else { return (.server, .random(in: 0.5...1.5)) }
            guard retryAfter <= longestRetryAfterWaited else { return nil }
            return (.server, min(retryAfter + .random(in: 0...1), maxBackoff))
        default:
            return nil
        }
    }

    /// Whether a read whose connection failed with `error` is sent again, and
    /// after how long: once a connection failure that passes
    /// (``isTransient(_:)``), after 0.5–1.5 s. A write never is.
    static func retry(
        afterConnectionFailure error: Error,
        isRead: Bool
    ) -> (cause: RetryCause, delay: TimeInterval)? {
        guard isRead, isTransient(error) else { return nil }
        return (.connection, .random(in: 0.5...1.5))
    }

    /// Whether `error` is a connection failure that usually passes by itself:
    /// the connection lost (`NSURLErrorNetworkConnectionLost`, -1005, typical
    /// on coming back from the background), no connection yet, or a host not
    /// reached. A timeout is not one (sending again lands on a server already
    /// slow), nor is a cancelled request.
    static func isTransient(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        switch code {
        case .networkConnectionLost, .notConnectedToInternet,
             .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }

    /// Whether a call whose connection to one host failed with `error` moves
    /// to the other host: a read after any failure to reach the host
    /// (``isConnectionFailure(_:)``), a write only when no connection was made
    /// (``provesNotSent(_:)``), since after a timeout or a lost connection the
    /// server may have it already.
    static func movesToFallback(after error: Error, isRead: Bool) -> Bool {
        isRead ? isConnectionFailure(error) : provesNotSent(error)
    }

    /// Whether `error` says the host could not be reached, as a block of its
    /// addresses does: a timeout (dropped packets), a refused connection, a
    /// name that does not resolve, a TLS handshake cut short. Not
    /// `.notConnectedToInternet`, where no host would answer, nor a cancelled
    /// request.
    ///
    /// `.secureConnectionFailed` is one: measured on 2026-11-10, a connection
    /// reset during the TLS handshake fails with it (-1200) in 0.01 s, and
    /// whether the LaLiga blocks reset or drop is not known. A captive portal
    /// gives it too; there the fallback fails the same way and the call ends
    /// in the primary's error.
    ///
    /// `.networkConnectionLost` is not: the connection was made, so the host
    /// was reached, and it is what a connection kept from before the app went
    /// to the background gives on coming back. The retry of
    /// ``isTransient(_:)`` sends the read to the primary again; if the host is
    /// blocked, that attempt cannot connect and moves to the fallback then.
    static func isConnectionFailure(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        switch code {
        case .timedOut, .cannotConnectToHost,
             .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed:
            return true
        default:
            return false
        }
    }

    /// Whether `error` proves the request never left: the name did not
    /// resolve, or the host refused the connection. A timeout and a failed
    /// TLS handshake do not prove it (the second is not documented to happen
    /// only before the request is sent), so a write that ends in them is not
    /// sent again anywhere.
    static func provesNotSent(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        switch code {
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }

    /// The real wait before a call is sent again.
    private static let sleep: @Sendable (TimeInterval) async throws -> Void = { seconds in
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}

// MARK: - Wire payloads

private struct CreateIdeaRequest: Encodable {
    let title: String
    let description: String?
    let anonymousId: String
    let email: String?

    enum CodingKeys: String, CodingKey {
        case title
        case description
        case anonymousId = "anonymous_id"
        case email
    }
}

private struct CreateVoteRequest: Encodable {
    let ideaId: String
    let anonymousId: String
    let email: String?

    enum CodingKeys: String, CodingKey {
        case ideaId = "idea_id"
        case anonymousId = "anonymous_id"
        case email
    }
}

private struct DeleteVoteRequest: Encodable {
    let ideaId: String
    let anonymousId: String

    enum CodingKeys: String, CodingKey {
        case ideaId = "idea_id"
        case anonymousId = "anonymous_id"
    }
}

private struct IdeaEnvelope: Decodable {
    let idea: Idea
    /// Absent on servers older than the idea's review flag.
    let pending: Bool?
}

/// How the team's review of one idea stands, from
/// `GET /api/widget/ideas/status`: its status and, for an idea the team
/// merged into another, that other idea's id.
struct FZIdeaReview: Sendable, Hashable {
    let status: IdeaReviewStatus
    /// The id of the idea this one was merged into (`merged_into`): only for
    /// a gone idea whose main idea the board shows. `nil` when the server
    /// leaves it out, sends `null`, an empty string or something else than a
    /// string, and for any other status.
    let mergedInto: String?

    init(status: IdeaReviewStatus, mergedInto: String? = nil) {
        self.status = status
        let trimmed = mergedInto?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.mergedInto = status == .gone && trimmed?.isEmpty == false ? trimmed : nil
    }
}

/// Response for `GET /api/widget/ideas/status`:
/// `{ "ideas": [{ "id", "status", "merged_into"? }] }`.
private struct IdeaReviewStatusResponse: Decodable {
    struct Entry: Decodable {
        let id: String
        /// Read as ``IdeaReviewStatus/pending`` when the server leaves it out.
        let status: IdeaReviewStatus?
        /// `nil` when missing, `null` or not a string: it never costs the
        /// entry, which reads as before.
        let mergedInto: String?

        private enum CodingKeys: String, CodingKey {
            case id, status, mergedInto
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            status = try container.decodeIfPresent(IdeaReviewStatus.self, forKey: .status)
            mergedInto = try? container.decodeIfPresent(String.self, forKey: .mergedInto)
        }
    }

    let ideas: [Entry]
}

/// The answer to a vote the server saved: what it says of the vote never undoes it.
private struct VoteEnvelope: Decodable {
    let vote: Vote

    private enum CodingKeys: String, CodingKey {
        case vote
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        vote = container.value(.vote, or: Vote())
    }
}

private struct HasVotedResponse: Decodable {
    let hasVoted: Bool
}

private struct HasVotedBatchRequest: Encodable {
    let ideaIds: [String]
    let anonymousId: String

    enum CodingKeys: String, CodingKey {
        case ideaIds = "idea_ids"
        case anonymousId = "anonymous_id"
    }
}

/// Response for `POST /api/widget/votes/batch`: a `{ ideaId: hasVoted }` map.
/// The dictionary keys are idea ids (UUIDs, no underscores) so the client's
/// `.convertFromSnakeCase` strategy leaves them untouched.
private struct HasVotedBatchResponse: Decodable {
    let votes: [String: Bool]
}

/// Body for `POST`/`DELETE /api/widget/ideas/{id}/subscribe`: carries only the
/// anonymous id (the idea id is in the path), mirroring the vote endpoints.
private struct SubscribeRequest: Encodable {
    let anonymousId: String

    enum CodingKeys: String, CodingKey {
        case anonymousId = "anonymous_id"
    }
}

/// Response for the subscribe/unsubscribe endpoints: `{ "subscribed": bool }`.
private struct SubscribeResponse: Decodable {
    let subscribed: Bool
}

private struct SubscribedBatchRequest: Encodable {
    let ideaIds: [String]
    let anonymousId: String

    enum CodingKeys: String, CodingKey {
        case ideaIds = "idea_ids"
        case anonymousId = "anonymous_id"
    }
}

/// Response for `POST /api/widget/subscriptions/batch`: a `{ ideaId: subscribed }`
/// map. Keys are idea ids (UUIDs, no underscores) so `.convertFromSnakeCase`
/// leaves them untouched — same shape as ``HasVotedBatchResponse``.
private struct SubscribedBatchResponse: Decodable {
    let subscriptions: [String: Bool]
}

private struct CreateCommentRequest: Encodable {
    let anonymousId: String
    let content: String
    let parentId: String?

    enum CodingKeys: String, CodingKey {
        case anonymousId = "anonymous_id"
        case content
        case parentId = "parent_id"
    }
}

private struct PostCommentEnvelope: Decodable {
    let comment: Comment
    /// `false` when the server does not say: the comment is saved either way.
    let pending: Bool

    private enum CodingKeys: String, CodingKey {
        case comment, pending
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        comment = try container.decode(Comment.self, forKey: .comment)
        pending = container.value(.pending, or: false)
    }
}

private struct IdentifyEnvelope: Decodable {
    let user: WidgetUser
}

/// Body for `POST /api/widget/users/identify`.
///
/// Encodes a **sparse** body: `anonymous_id` is always written, but each
/// optional field is encoded **only when non-nil**. This is what makes the
/// upsert a sparse merge — an omitted key tells the backend "leave this field
/// as-is" rather than "set it to null". A synthesised `Codable` would emit
/// explicit `null`s for `nil` optionals (it uses `encodeIfPresent` for keys but
/// still includes the key as JSON `null` only when the value is some; however to
/// be unambiguous and never transmit a key for a nil field we encode manually).
private struct IdentifyRequest: Encodable {
    let anonymousId: String
    let email: String?
    let name: String?
    let customId: String?
    let paymentPerMonth: Double?

    enum CodingKeys: String, CodingKey {
        case anonymousId = "anonymous_id"
        case email
        case name
        case customId = "custom_id"
        case paymentPerMonth = "payment_per_month"
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(anonymousId, forKey: .anonymousId)
        // `encodeIfPresent` omits the key entirely when the value is nil, so the
        // outgoing JSON only ever contains fields the caller actually supplied.
        try container.encodeIfPresent(email, forKey: .email)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(customId, forKey: .customId)
        try container.encodeIfPresent(paymentPerMonth, forKey: .paymentPerMonth)
    }
}

extension Array {
    /// The elements in order, `size` to a batch, the last one shorter when
    /// they do not divide evenly. Empty for an empty array.
    func fzBatches(of size: Int) -> [[Element]] {
        precondition(size > 0)
        return stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
