import Foundation

/// A self-contained `URLProtocol` that serves canned JSON for every Feedzzie
/// `/api/widget/*` request, so the Example app renders its real SwiftUI views
/// populated with realistic data — no backend, no API key required.
///
/// The SDK's `FeedzzieAPIClient` talks through `URLSession.shared`, and
/// `URLProtocol.registerClass(_:)` inserts this protocol at the top of the
/// class list consulted by the shared session. Registering it in the App's
/// `init()` **before** `Feedzzie.configure(...)` therefore intercepts every
/// request regardless of host, so `environment` can stay `.production`.
///
/// Responses are chosen purely by **path + HTTP method** (the host is ignored).
/// All dates are ISO8601 with fractional seconds and all keys are snake_case,
/// matching what the SDK decodes with `.convertFromSnakeCase`.
final class DemoMockURLProtocol: URLProtocol, @unchecked Sendable {

    // MARK: - URLProtocol

    /// Only intercept Feedzzie widget traffic; everything else falls through to
    /// the system loader (e.g. `AsyncImage`, analytics, etc.).
    override class func canInit(with request: URLRequest) -> Bool {
        guard let path = request.url?.path else { return false }
        return path.hasPrefix("/api/widget/")
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        DemoMockURLProtocol.requestLock.withLock { DemoMockURLProtocol.widgetRequests += 1 }
        let path = request.url?.path ?? ""
        let method = (request.httpMethod ?? "GET").uppercased()
        DemoMockURLProtocol.logRequest(method: method, url: request.url)
        DemoMockURLProtocol.logVersionHeader(of: request)
        let isIdeasPage = path == "/api/widget/ideas" && method == "GET"
        let isConfig = path == "/api/widget/config" && method == "GET"
        switch ProcessInfo.processInfo.environment["FZ_DEMO_NETWORK"] {
        case "offline":
            // No network at all: every request fails before it leaves.
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        case "down":
            // The server answers, with a 503 to every request.
            answer(status: 503, json: #"{"error":"Service Unavailable"}"#)
            return
        case "slow-timeout" where isIdeasPage:
            // The list takes `FZ_DEMO_SLOW_SECONDS` (3 by default) and then
            // times out, as a blocked host that drops the packets does.
            let delay = ProcessInfo.processInfo.environment["FZ_DEMO_SLOW_SECONDS"].flatMap(TimeInterval.init) ?? 3
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
                guard !DemoMockURLProtocol.requestLock.withLock({ isStopped }) else { return }
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            }
            return
        default:
            break
        }
        if isIdeasPage, DemoMockURLProtocol.losesConnection() {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        if isConfig, DemoMockURLProtocol.isConfigDown {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        let delay = isConfig ? DemoMockURLProtocol.configDelay : isIdeasPage ? DemoMockURLProtocol.reloadDelay(for: request) : nil
        if let delay {
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
                guard !DemoMockURLProtocol.requestLock.withLock({ isStopped }) else { return }
                answer(path: path, method: method)
            }
            return
        }
        answer(path: path, method: method)
    }

    override func stopLoading() {
        DemoMockURLProtocol.requestLock.withLock { isStopped = true }
    }

    /// Sends the canned response for `path` and `method`.
    private func answer(path: String, method: String) {
        var (status, json) = DemoMockURLProtocol.response(path: path, method: method)
        if path == "/api/widget/ideas", method == "POST" {
            let sent = DemoMockURLProtocol.sentBody(of: request)
            if let forced = DemoMockURLProtocol.nextForcedIdeaAnswer() {
                status = forced
                json = #"{"error":"The demo server answers \#(forced)"}"#
            } else if !DemoMockURLProtocol.allowsSubmissions {
                status = 403
                json = #"{"error":"Anonymous ideas are turned off on this board"}"#
            } else if DemoMockURLProtocol.requiresEmail, sent["email"] == nil {
                status = 400
                json = #"{"error":"Email is required"}"#
            } else {
                json = DemoMockURLProtocol.createdIdea(echoing: sent)
            }
        }
        if path == "/api/widget/ideas", method == "GET" {
            json = DemoMockURLProtocol.ideasPage(for: request)
        }
        if path == "/api/widget/ideas/status", method == "GET" {
            json = DemoMockURLProtocol.reviewStatus(echoing: request)
        }
        answer(status: status, json: json)
    }

    /// Sends `status` with the body `json`.
    private func answer(status: Int, json: String) {
        let url = request.url ?? URL(string: "https://feedzzie.com")!
        let http = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!

        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    // MARK: - A lost connection and a slow reload

    private static let requestLock = NSLock()
    /// How many `POST /api/widget/ideas` this launch has received.
    nonisolated(unsafe) private static var ideaPosts = 0

    /// `FZ_DEMO_POST_IDEA`: the statuses the first `POST /api/widget/ideas` of
    /// this launch answer, in order (`410,503`: the first is refused, the
    /// second gets a 503); the ones after them are created as usual.
    private static func nextForcedIdeaAnswer() -> Int? {
        let forced = (ProcessInfo.processInfo.environment["FZ_DEMO_POST_IDEA"] ?? "")
            .split(separator: ",")
            .compactMap { Int($0) }
        let index = requestLock.withLock {
            ideaPosts += 1
            return ideaPosts - 1
        }
        return index < forced.count ? forced[index] : nil
    }
    /// How many `GET /api/widget/ideas` this launch has received.
    nonisolated(unsafe) private static var ideasRequests = 0
    /// How many `/api/widget/*` requests of any kind this launch has received.
    nonisolated(unsafe) private static var widgetRequests = 0

    /// How many `/api/widget/*` requests of any kind this launch has received
    /// so far, a request sent once more included. `FZ_DEMO_TABS_WATCH` notes
    /// it, so a test can tell a pull sent nothing.
    static var requestsSoFar: Int {
        requestLock.withLock { widgetRequests }
    }
    /// Whether the system stopped this request while it waited to answer.
    nonisolated(unsafe) private var isStopped = false

    /// Whether this `GET /api/widget/ideas` loses its connection
    /// (`NSURLErrorNetworkConnectionLost`, -1005, as on coming back from the
    /// background) under `FZ_DEMO_NETWORK`: `lost-once` the first request
    /// only, `lost` every one (the board cannot load), `lost-after-first`
    /// every one after the first (the board loads, then a reload fails with
    /// its ideas on screen).
    private static func losesConnection() -> Bool {
        let count = requestLock.withLock {
            ideasRequests += 1
            return ideasRequests
        }
        switch ProcessInfo.processInfo.environment["FZ_DEMO_NETWORK"] {
        case "lost-once": return count == 1
        case "lost": return true
        case "lost-after-first": return count > 1
        default: return false
        }
    }

    /// The seconds in `FZ_DEMO_SLOW_RELOADS`, for a reload: every first page
    /// of `GET /api/widget/ideas` after the first request (a new tab or
    /// order, a pull, a return to the board) takes that long to answer, so a
    /// test can look at the board during a reload; `0.45` is about what
    /// feedzzie.com takes. A next page (`page` 2 and on) and a read of ideas
    /// by id ("My ideas") answer at once: they are not reloads. `nil` for the
    /// first request and without that variable.
    private static func reloadDelay(for request: URLRequest) -> TimeInterval? {
        guard let delay = ProcessInfo.processInfo.environment["FZ_DEMO_SLOW_RELOADS"].flatMap(TimeInterval.init) else {
            return nil
        }
        let query = request.url
            .flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems ?? []
        let isFirstPage = (query.first { $0.name == "page" }?.value ?? "1") == "1"
        let isByID = query.contains { $0.name == "ids" }
        guard isFirstPage, !isByID else { return nil }
        return requestLock.withLock { ideasRequests } > 1 ? delay : nil
    }

    /// `FZ_DEMO_REQUEST_LOG=<path>`: every `/api/widget/*` request of this
    /// launch, one line each (`GET /api/widget/ideas?page=1&per_page=20`),
    /// appended to that file as it arrives, so a test can tell what a tap or
    /// a return sent.
    private static func logRequest(method: String, url: URL?) {
        guard let path = ProcessInfo.processInfo.environment["FZ_DEMO_REQUEST_LOG"], let url else { return }
        let line = "\(method) \(url.path)" + (url.query.map { "?\($0)" } ?? "") + "\n"
        requestLock.withLock {
            if !FileManager.default.fileExists(atPath: path) {
                FileManager.default.createFile(atPath: path, contents: nil)
            }
            guard let file = FileHandle(forWritingAtPath: path) else { return }
            defer { try? file.close() }
            _ = try? file.seekToEnd()
            file.write(Data(line.utf8))
        }
    }

    /// `FZ_DEMO_HEADER_LOG=<path>`: notes the `X-Feedzzie-SDK-Version`
    /// header of each `/api/widget/*` request, one line each (`-` when it is
    /// missing), so a test can check what the SDK sends.
    private static func logVersionHeader(of request: URLRequest) {
        guard let path = ProcessInfo.processInfo.environment["FZ_DEMO_HEADER_LOG"] else { return }
        let line = (request.value(forHTTPHeaderField: "X-Feedzzie-SDK-Version") ?? "-") + "\n"
        requestLock.withLock {
            if !FileManager.default.fileExists(atPath: path) {
                FileManager.default.createFile(atPath: path, contents: nil)
            }
            guard let file = FileHandle(forWritingAtPath: path) else { return }
            defer { try? file.close() }
            _ = try? file.seekToEnd()
            file.write(Data(line.utf8))
        }
    }

    /// One for each reload so far under `FZ_DEMO_SLOW_RELOADS`, which adds to
    /// the number of ideas in `counts`: the "All" tab changes when a reload
    /// ends, so a test can tell it ran and when.
    private static func reloadsSoFar() -> Int {
        guard ProcessInfo.processInfo.environment["FZ_DEMO_SLOW_RELOADS"] != nil else { return 0 }
        return requestLock.withLock { max(ideasRequests - 1, 0) }
    }

    /// `FZ_DEMO_CONFIG=down`: `GET /api/widget/config` loses its connection on
    /// every request, while the ideas still load.
    private static var isConfigDown: Bool {
        ProcessInfo.processInfo.environment["FZ_DEMO_CONFIG"] == "down"
    }

    /// The seconds in `FZ_DEMO_SLOW_CONFIG`: how long
    /// `GET /api/widget/config` takes to answer, so a test can look at the
    /// board and the new-idea form before it does. `nil` without that variable.
    private static var configDelay: TimeInterval? {
        ProcessInfo.processInfo.environment["FZ_DEMO_SLOW_CONFIG"].flatMap(TimeInterval.init)
    }

    // MARK: - Routing

    /// Maps a request to `(statusCode, jsonBody)` by path + method.
    private static func response(path: String, method: String) -> (Int, String) {
        // Comments live under /api/widget/ideas/{id}/comments — match first so
        // the plain /ideas branch doesn't swallow them.
        if path.hasPrefix("/api/widget/ideas/"), path.hasSuffix("/comments") {
            return method == "POST" ? (201, postedComment) : (200, comments)
        }

        switch (path, method) {
        case ("/api/widget/config", "GET"):
            return (200, config)
        case ("/api/widget/ideas", "GET"):
            return (200, "")  // built from the request in `startLoading()`
        case ("/api/widget/ideas", "POST"):
            return (201, "")  // built from the request in `startLoading()`
        case ("/api/widget/ideas/status", "GET"):
            return (200, "")  // built from the request in `startLoading()`
        case ("/api/widget/votes", "GET"):
            return (200, hasVoted)
        case ("/api/widget/votes/batch", "POST"):
            return (200, votesBatch)
        case ("/api/widget/votes", "POST"):
            return allowsVotes ? (201, castVote) : (403, #"{"error":"Anonymous votes are turned off on this board"}"#)
        case ("/api/widget/votes", "DELETE"):
            return (200, #"{"success":true}"#)
        default:
            return (404, #"{"error":"No demo mock for \#(method) \#(path)"}"#)
        }
    }

    // MARK: - Canned payloads

    /// `FZ_DEMO_REQUIRE_EMAIL=on`: a board with `require_email` on, which
    /// refuses an idea sent without an email, as the server does.
    private static var requiresEmail: Bool {
        ProcessInfo.processInfo.environment["FZ_DEMO_REQUIRE_EMAIL"] == "on"
    }

    /// `FZ_DEMO_SERVER=future`: a server newer than this SDK. It leaves out most
    /// settings, adds fields and answers a review status the SDK has never seen,
    /// sends the columns that may be `null` as `null` and its `counts` in
    /// another shape.
    private static var isFutureServer: Bool {
        ProcessInfo.processInfo.environment["FZ_DEMO_SERVER"] == "future"
    }

    /// `FZ_DEMO_REQUIRE_APPROVAL`: the board's `require_approval` in
    /// `/config`, `on` or `off`. Unset, `/config` leaves the field out, as a
    /// server that predates it does.
    private static var requireApprovalSetting: String {
        switch ProcessInfo.processInfo.environment["FZ_DEMO_REQUIRE_APPROVAL"] {
        case "on": #""require_approval": true,"#
        case "off": #""require_approval": false,"#
        default: ""
        }
    }

    /// `FZ_DEMO_ALLOW_VOTES=off`: a board with `allow_anonymous_votes` off,
    /// which refuses a vote with a 403, as the server does.
    private static var allowsVotes: Bool {
        ProcessInfo.processInfo.environment["FZ_DEMO_ALLOW_VOTES"] != "off"
    }

    /// `FZ_DEMO_ALLOW_SUBMISSIONS=off`: a board with
    /// `allow_anonymous_submissions` off, which refuses an idea with a 403, as
    /// the server does.
    private static var allowsSubmissions: Bool {
        ProcessInfo.processInfo.environment["FZ_DEMO_ALLOW_SUBMISSIONS"] != "off"
    }

    /// `GET /api/widget/config`
    private static var config: String {
        if isFutureServer {
            return """
            {
              "organization": { "name": "Acme", "slug": "acme", "plan": "scale" },
              "settings": { "show_branding": false, "branding": { "accent_color": "#123456" }, "theme_schema": 2 },
              "roadmap": { "columns": ["open", "planned"] }
            }
            """
        }
        return """
        {
          "organization": { "name": "Acme", "slug": "acme", "logo_url": null },
          "settings": {
            "is_enabled": true,
            "primary_color": "#6366f1",
            "position": "bottom-right",
            "button_text": "Feedback",
            "show_branding": true,
            "require_email": \(requiresEmail),
            "allow_anonymous_votes": \(allowsVotes),
            "allow_anonymous_submissions": \(allowsSubmissions),
            \(requireApprovalSetting)
            "branding": {}
          }
        }
        """
    }

    /// `GET /api/widget/ideas` as the server answers it: ``ideas`` (or the
    /// 64 of ``longBoard`` with `FZ_DEMO_BOARD=long`) cut to its first
    /// `FZ_DEMO_IDEAS` entries when that is set (so a screenshot can show the
    /// end of a short board, `2`, or its empty state, `0`), then the ones in
    /// the asked `status`, ordered as feedzzie.com orders them: the most
    /// votes first or, with `sort=recent`, the most recent first, then the
    /// greater id; cut to the asked `page` of `per_page`, with `hasMore`, and
    /// the `counts` of every status, which `FZ_DEMO_COUNTS=off` leaves out as
    /// an older server would. Asked by `ids` ("My ideas"), only the public
    /// ideas among them, "My ideas"' own public one (``DemoMyIdeas``)
    /// included.
    private static func ideasPage(for request: URLRequest) -> String {
        let environment = ProcessInfo.processInfo.environment
        let query = request.url
            .flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }

        let object = (try? JSONSerialization.jsonObject(with: Data(ideas.utf8))) as? [String: Any] ?? [:]
        var all = environment["FZ_DEMO_BOARD"] == "long" ? longBoard : object["ideas"] as? [[String: Any]] ?? []
        if environment["FZ_DEMO_CONTENT"] == "hazlo" {
            all = all.map(hazloIdea)
        }
        if let limit = environment["FZ_DEMO_IDEAS"].flatMap(Int.init) {
            all = Array(all.prefix(max(limit, 0)))
        }
        if isFutureServer {
            all = all.map(futureIdea)
        }
        // `FZ_DEMO_STATUS=idea-dark-mode=planned,idea-watch-app=closed`: those
        // ideas stand at those statuses, so a later launch can show an idea
        // the device follows moving on.
        let moved = Dictionary(
            (environment["FZ_DEMO_STATUS"] ?? "").split(separator: ",").compactMap { pair -> (String, String)? in
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                return parts.count == 2 ? (parts[0], parts[1]) : nil
            },
            uniquingKeysWith: { $1 }
        )
        if !moved.isEmpty {
            all = all.map { idea in
                var idea = idea
                if let id = idea["id"] as? String, let status = moved[id] { idea["status"] = status }
                return idea
            }
        }

        var shown = all
        if let status = value("status") {
            shown = shown.filter { $0["status"] as? String == status }
        }
        if let ids = value("ids") {
            let asked = Set(ids.lowercased().split(separator: ",").map(String.init))
            shown = (all + [DemoMyIdeas.publicIdea]).filter { asked.contains(($0["id"] as? String ?? "").lowercased()) }
        }
        let byDate = value("sort") == "recent"
        shown.sort { first, second in
            if byDate {
                let (a, b) = (first["created_at"] as? String ?? "", second["created_at"] as? String ?? "")
                if a != b { return a > b }
            } else {
                let (a, b) = (first["vote_count"] as? Int ?? 0, second["vote_count"] as? Int ?? 0)
                if a != b { return a > b }
            }
            return (first["id"] as? String ?? "") > (second["id"] as? String ?? "")
        }

        let pageNumber = max(value("page").flatMap(Int.init) ?? 1, 1)
        let perPage = max(value("per_page").flatMap(Int.init) ?? 20, 1)
        let start = min((pageNumber - 1) * perPage, shown.count)
        let rows = Array(shown[start..<min(start + perPage, shown.count)])
        let hasMore = start + rows.count < shown.count
        var page: [String: Any] = [
            "ideas": rows,
            "total": shown.count,
            "hasMore": hasMore,
            "pagination": [
                "page": pageNumber, "per_page": perPage, "total": shown.count,
                "total_pages": max((shown.count + perPage - 1) / perPage, 1), "has_more": hasMore,
            ],
        ]
        if environment["FZ_DEMO_COUNTS"] != "off" {
            var counts: [String: Int] = ["all": all.count + reloadsSoFar()]
            for status in ["open", "under_consideration", "planned", "in_progress", "shipped", "closed"] {
                counts[status] = all.filter { $0["status"] as? String == status }.count
            }
            page["counts"] = counts
        }
        if isFutureServer {
            page["counts"] = ["open": ["ideas": 3]]
        }
        let data = (try? JSONSerialization.data(withJSONObject: page)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// `FZ_DEMO_SERVER=future`: `idea` with a field the SDK does not know, its
    /// comment count at `null` and a topic with no colour, as the columns allow.
    private static func futureIdea(_ idea: [String: Any]) -> [String: Any] {
        var idea = idea
        idea["reactions"] = ["👍": 3]
        idea["comment_count"] = NSNull()
        if var topic = idea["topic"] as? [String: Any] {
            topic["color"] = NSNull()
            idea["topic"] = topic
        }
        return idea
    }

    /// `idea` with the title and description the Hazlo app's board shows in
    /// its place, in the app's language (Spanish, German or English), under
    /// `FZ_DEMO_CONTENT=hazlo`: long words such as "estadísticas" or
    /// "Sperrbildschirm" for the screenshots at the largest text sizes.
    private static func hazloIdea(_ idea: [String: Any]) -> [String: Any] {
        let language = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en"
        guard let id = idea["id"] as? String,
              let texts = hazloTexts[id]?[language] ?? hazloTexts[id]?["en"]
        else { return idea }
        var idea = idea
        idea["title"] = texts.title
        idea["description"] = texts.description
        return idea
    }

    /// Per idea id, per language: the Hazlo app's idea in its place.
    private static let hazloTexts: [String: [String: (title: String, description: String)]] = [
        "idea-dark-mode": [
            "es": ("Exportar las estadísticas en CSV", "Para mirar mis rachas en una hoja de cálculo."),
            "de": ("Statistiken als CSV exportieren", "Damit ich meine Serien in einer Tabelle ansehen kann."),
            "en": ("Export statistics as CSV", "So I can look at my streaks in a spreadsheet."),
        ],
        "idea-watch-app": [
            "es": ("Más iconos para los hábitos", "Sobre todo de deporte y de estudio."),
            "de": ("Mehr Symbole für die Gewohnheiten", "Vor allem für Sport und Lernen."),
            "en": ("More icons for habits", "Especially for sports and studying."),
        ],
        "idea-export-csv": [
            "es": ("Recordatorio al llegar a un lugar", "Que me avise del gimnasio cuando paso cerca."),
            "de": ("Erinnerung beim Ankommen an einem Ort", "Dass sie mich ans Fitnessstudio erinnert, wenn ich vorbeikomme."),
            "en": ("Reminder when I arrive somewhere", "Remind me about the gym when I walk past it."),
        ],
        "idea-lock-widget": [
            "es": ("Racha en la pantalla de bloqueo", "Un widget pequeño con la racha de hoy."),
            "de": ("Serie auf dem Sperrbildschirm", "Ein kleines Widget mit der heutigen Serie."),
            "en": ("Streak on the Lock Screen", "A small widget with today's streak."),
        ],
        "idea-widget-support": [
            "es": ("Hábitos cada dos semanas", "Algunos no son semanales, como regar las plantas grandes."),
            "de": ("Gewohnheiten alle zwei Wochen", "Manche sind nicht wöchentlich, wie die großen Pflanzen gießen."),
            "en": ("Habits every two weeks", "Some aren't weekly, like watering the big plants."),
        ],
        "idea-face-id": [
            "es": ("Notas con fotos", "Para guardar cómo va el huerto."),
            "de": ("Notizen mit Fotos", "Um festzuhalten, wie der Garten wächst."),
            "en": ("Notes with photos", "To keep track of how the garden grows."),
        ],
        "idea-offline-mode": [
            "es": ("Temporizador para los hábitos con minutos", "Que cuente el tiempo mientras medito."),
            "de": ("Timer für Gewohnheiten mit Minuten", "Damit die Zeit beim Meditieren mitläuft."),
            "en": ("Timer for habits with minutes", "So it counts the time while I meditate."),
        ],
    ]

    /// `GET /api/widget/ideas` — seven ideas spread across the statuses.
    /// The first idea's id (`idea-dark-mode`) is the one used by the "detail"
    /// demo screen, and the comments mock serves comments for any idea id.
    /// Six of them carry an `author_ref`, so "Block author" shows: "Dark mode"
    /// and "Export to CSV" share an author, two come from the team, and
    /// "Offline mode" has none, as an older server would send it.
    static let ideas = """
    {
      "ideas": [
        {
          "id": "idea-dark-mode",
          "title": "Dark mode",
          "description": "A true black theme for OLED screens so late-night browsing is easier on the eyes.",
          "status": "open",
          "vote_count": 48,
          "comment_count": 5,
          "created_at": "2026-05-12T10:00:00.000Z",
          "topic": { "name": "UI", "color": "#6366f1" },
          "author_ref": "author-ana"
        },
        {
          "id": "idea-watch-app",
          "title": "Apple Watch app",
          "description": "Glanceable complications and quick actions right from the wrist.",
          "status": "open",
          "vote_count": 34,
          "comment_count": 0,
          "created_at": "2026-05-28T14:30:00.000Z",
          "topic": { "name": "Platforms", "color": "#0ea5e9" },
          "author_ref": "author-ben"
        },
        {
          "id": "idea-export-csv",
          "title": "Export to CSV",
          "description": "Let me download all my data as a spreadsheet for reporting.",
          "status": "under_consideration",
          "vote_count": 22,
          "comment_count": 3,
          "created_at": "2026-04-19T09:15:00.000Z",
          "topic": { "name": "Data", "color": "#f59e0b" },
          "author_ref": "author-ana"
        },
        {
          "id": "idea-lock-widget",
          "title": "Lock Screen widget for today",
          "description": "Tick off today's items without opening the app, mornings especially.",
          "status": "planned",
          "vote_count": 29,
          "comment_count": 1,
          "created_at": "2026-06-20T07:30:00.000Z",
          "topic": { "name": "iOS", "color": "#0ea5e9" },
          "author_ref": "author-cleo"
        },
        {
          "id": "idea-widget-support",
          "title": "Widget support",
          "description": "Home Screen and Lock Screen widgets to see key stats at a glance.",
          "status": "in_progress",
          "vote_count": 17,
          "comment_count": 2,
          "created_at": "2026-06-02T16:45:00.000Z",
          "topic": null,
          "author_ref": "author-team"
        },
        {
          "id": "idea-face-id",
          "title": "Face ID lock",
          "description": "Protect the app behind Face ID / Touch ID for privacy.",
          "status": "shipped",
          "vote_count": 41,
          "comment_count": 8,
          "created_at": "2026-03-08T11:20:00.000Z",
          "topic": { "name": "Security", "color": "#10b981" },
          "author_ref": "author-team"
        },
        {
          "id": "idea-offline-mode",
          "title": "Offline mode",
          "description": "Read and queue changes without a connection, syncing later.",
          "status": "closed",
          "vote_count": 3,
          "comment_count": 1,
          "created_at": "2026-02-14T08:05:00.000Z",
          "topic": null
        }
      ],
      "total": 7,
      "hasMore": false,
      "pagination": {
        "page": 1,
        "per_page": 20,
        "total": 7,
        "total_pages": 1,
        "has_more": false
      }
    }
    """

    /// `FZ_DEMO_BOARD=long`: a board of 64 made-up ideas, more than three
    /// pages of 20, titled "Idea 01" to "Idea 64" in every language. By
    /// votes, ideas 01–30 are open (100 to 71 votes), 31–44 planned (70 to
    /// 57), 45–54 in progress (56 to 47) and 55–64 shipped (10 to 1), so the
    /// first page of "All" holds only open ideas and "Shipped" is far from
    /// it; each is a day older than the one before it.
    static var longBoard: [[String: Any]] {
        (1...64).map(longIdea)
    }

    /// Idea `number` of ``longBoard``.
    private static func longIdea(_ number: Int) -> [String: Any] {
        let (status, votes): (String, Int) = switch number {
        case 1...30: ("open", 101 - number)
        case 31...44: ("planned", 101 - number)
        case 45...54: ("in_progress", 101 - number)
        default: ("shipped", 65 - number)
        }
        let created = Date(timeIntervalSince1970: 1_790_000_000 - Double(number) * 86_400)
        return [
            "id": String(format: "idea-long-%02d", number),
            "title": String(format: "Idea %02d", number),
            "description": "A made-up idea, to fill a long board.",
            "status": status,
            "vote_count": votes,
            "comment_count": 0,
            "created_at": ISO8601DateFormatter().string(from: created),
            "topic": NSNull(),
            "author_ref": String(format: "author-long-%02d", number),
        ]
    }

    /// `GET /api/widget/ideas/{id}/comments` — three comments: a named
    /// top-level comment, a threaded "Team" admin reply, and an anonymous one.
    /// Never includes `anonymous_id` (privacy).
    private static let comments = """
    {
      "comments": [
        {
          "id": "comment-1",
          "content": "Yes please! I use the app at night and the bright white is rough on the eyes.",
          "author_name": "Sarah Chen",
          "is_admin": false,
          "parent_id": null,
          "created_at": "2026-05-13T09:30:00.000Z"
        },
        {
          "id": "comment-2",
          "content": "Great news — dark mode is on our roadmap for the next release. Thanks for the votes!",
          "author_name": "Team",
          "is_admin": true,
          "parent_id": "comment-1",
          "created_at": "2026-05-14T15:12:00.000Z"
        },
        {
          "id": "comment-3",
          "content": "Would love a scheduled auto-switch at sunset too.",
          "author_name": null,
          "is_admin": false,
          "parent_id": null,
          "created_at": "2026-05-15T20:47:00.000Z"
        }
      ],
      "pagination": {
        "page": 1,
        "per_page": 20,
        "total": 3,
        "total_pages": 1,
        "has_more": false
      }
    }
    """

    /// `GET /api/widget/votes`
    private static let hasVoted = #"{"hasVoted":false}"#

    /// `POST /api/widget/votes/batch` — the ideas listed in `FZ_DEMO_VOTED`
    /// (comma-separated ids, e.g. `idea-dark-mode`) come back voted, so a
    /// screenshot can show a cast vote; none otherwise.
    private static var votesBatch: String {
        let voted = (ProcessInfo.processInfo.environment["FZ_DEMO_VOTED"] ?? "")
            .split(separator: ",")
            .map { #""\#($0)":true"# }
        return #"{"votes":{"# + voted.joined(separator: ",") + "}}"
    }

    /// `POST /api/widget/votes`
    private static let castVote = """
    {
      "vote": {
        "id": "vote-new",
        "idea_id": "idea-dark-mode",
        "anonymous_id": "demo-anon",
        "created_at": "2026-07-05T12:00:00.000Z"
      }
    }
    """

    /// `DELETE /api/widget/votes` handled inline (see `response(path:method:)`).

    /// `POST /api/widget/ideas`: the idea as sent, public at once, or awaiting
    /// review with `FZ_DEMO_REVIEW=on`, as on a board that reviews each idea
    /// before it is public (the board then shows it "In review").
    private static func createdIdea(echoing sent: [String: Any]) -> String {
        let object: [String: Any] = [
            "idea": [
                "id": "idea-new-\(UUID().uuidString.prefix(8))",
                "title": sent["title"] as? String ?? "Your new idea",
                "description": (sent["description"] as? String).map { $0 as Any } ?? NSNull(),
                "status": "open",
                "vote_count": 0,
                "comment_count": 0,
                "created_at": ISO8601DateFormatter().string(from: Date()),
                "topic": NSNull(),
                "author_ref": "author-you",
            ],
            "pending": ProcessInfo.processInfo.environment["FZ_DEMO_REVIEW"] == "on",
        ]
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// The JSON body of `request`.
    private static func sentBody(of request: URLRequest) -> [String: Any] {
        (request.httpBodyStream.flatMap(readAll) ?? request.httpBody)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    /// `GET /api/widget/ideas/status`: every idea asked about still awaits
    /// review, so the ideas sent with `FZ_DEMO_REVIEW=on` stay "In review",
    /// but for "My ideas"' rejected one, gone, and its public one, approved
    /// (``DemoMyIdeas``). `FZ_DEMO_SERVER=future` answers a status this SDK
    /// has never seen.
    private static func reviewStatus(echoing request: URLRequest) -> String {
        let ids = request.url
            .flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems?.first { $0.name == "ids" }?
            .value?.split(separator: ",") ?? []
        let pending = isFutureServer ? "needs_changes" : "pending"
        func status(of id: String) -> String {
            switch id.lowercased() {
            case DemoMyIdeas.rejectedID, DemoMyIdeas.mergedID, DemoMyIdeas.mergedHiddenID: return "gone"
            case DemoMyIdeas.publicID: return "approved"
            default: return pending
            }
        }
        // `FZ_DEMO_MY_IDEAS=merged` (``DemoMyIdeas``): the merged ones say which
        // idea they were merged into (`merged_into`); the rejected one sends
        // `merged_into: null`, which reads as no merge.
        let object = ["ideas": ids.map { id -> [String: Any] in
            var entry: [String: Any] = ["id": String(id), "status": status(of: String(id))]
            if DemoMyIdeas.isMerged, let main = DemoMyIdeas.mergedInto[String(id).lowercased()] {
                entry["merged_into"] = main.map { $0 as Any } ?? NSNull()
            }
            return entry
        }]
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// The whole body of a request stream (URLSession moves `httpBody` there).
    private static func readAll(_ stream: InputStream) -> Data? {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }

    /// `POST /api/widget/ideas/{id}/comments`
    private static let postedComment = """
    {
      "comment": {
        "id": "comment-new",
        "content": "Thanks for your comment!",
        "author_name": "You",
        "is_admin": false,
        "parent_id": null,
        "created_at": "2026-07-05T12:00:00.000Z"
      },
      "pending": false
    }
    """
}

/// `FZ_DEMO_MY_IDEAS=mixed`: a device that sent three ideas before FeedzzieKit
/// had "My ideas", as 0.3.0 left them in the SDK's suite, by its keys: two
/// awaiting review in `com.feedzzie.sdk.pendingIdeas` (one sent today, one nine
/// days ago) and all three in `com.feedzzie.sdk.ownIdeaIDs`. The server says
/// the one of nine days ago is gone (rejected) and lists the third as public,
/// with 58 votes, open, created two days ago. "My ideas" then shows what the
/// design shows: in review, published and not published. The titles are the
/// design's, in Spanish, German or English.
enum DemoMyIdeas {
    static let reviewID = "idea-mine-review"
    static let rejectedID = "idea-mine-rejected"
    static let publicID = "idea-mine-templates"
    /// `FZ_DEMO_MY_IDEAS=merged`: an idea merged into the board's "Dark mode",
    /// and one merged into an idea the board does not list.
    static let mergedID = "idea-mine-merged"
    static let mergedHiddenID = "idea-mine-merged-hidden"

    /// `FZ_DEMO_MY_IDEAS=video`: only the idea merged into "Dark mode", for
    /// the SDK's demo video (`FeedzzieDemoVideoUITests`), whose "My ideas"
    /// shows it next to the idea the video sends.
    static var isVideo: Bool { ProcessInfo.processInfo.environment["FZ_DEMO_MY_IDEAS"] == "video" }

    static var isMerged: Bool { ProcessInfo.processInfo.environment["FZ_DEMO_MY_IDEAS"] == "merged" || isVideo }

    /// What `GET /api/widget/ideas/status` answers as `merged_into`, by id
    /// (`nil` → `null`).
    static let mergedInto: [String: String?] = [
        mergedID: "idea-dark-mode",
        mergedHiddenID: "idea-not-on-the-board",
        rejectedID: nil,
    ]

    private static let titles: [String: [String: String]] = [
        mergedID: [
            "es": "Tema nocturno para la app",
            "en": "Night theme for the app",
        ],
        mergedHiddenID: [
            "es": "Colores más tranquilos",
            "en": "Calmer colors",
        ],
        reviewID: [
            "es": "Recordatorio que se adapte a mi horario",
            "de": "Erinnerung, die zu meinem Tagesablauf passt",
            "en": "A reminder that fits my schedule",
        ],
        publicID: [
            "es": "Plantillas para empezar más rápido",
            "de": "Vorlagen für einen schnelleren Start",
            "en": "Templates to start faster",
        ],
        rejectedID: [
            "es": "Una idea con datos personales",
            "de": "Eine Idee mit persönlichen Daten",
            "en": "An idea with personal data",
        ],
    ]

    private static func title(_ id: String) -> String {
        let language = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en"
        return titles[id]?[language] ?? titles[id]?["en"] ?? id
    }

    /// Writes the three ideas as 0.3.0 kept them, when the launch asks for it.
    static func seedIfAsked() {
        if isMerged, let suite = UserDefaults(suiteName: "com.feedzzie.sdk") {
            let now = Date()
            var pending: [[String: Any]] = [
                ["id": mergedID, "title": title(mergedID), "submittedAt": now.timeIntervalSinceReferenceDate],
                ["id": mergedHiddenID, "title": title(mergedHiddenID),
                 "submittedAt": now.addingTimeInterval(-3 * 86_400).timeIntervalSinceReferenceDate],
                ["id": rejectedID, "title": title(rejectedID),
                 "submittedAt": now.addingTimeInterval(-9 * 86_400).timeIntervalSinceReferenceDate],
            ]
            if isVideo {
                pending = Array(pending.prefix(1))
            }
            suite.set(try? JSONSerialization.data(withJSONObject: pending), forKey: "com.feedzzie.sdk.pendingIdeas")
            suite.set(pending.compactMap { $0["id"] as? String }, forKey: "com.feedzzie.sdk.ownIdeaIDs")
            return
        }
        guard ProcessInfo.processInfo.environment["FZ_DEMO_MY_IDEAS"] == "mixed",
              let suite = UserDefaults(suiteName: "com.feedzzie.sdk")
        else { return }
        let now = Date()
        // As 0.3.0's JSONEncoder wrote them: `submittedAt` in seconds since 2001.
        let pending: [[String: Any]] = [
            ["id": reviewID, "title": title(reviewID), "submittedAt": now.timeIntervalSinceReferenceDate],
            ["id": rejectedID, "title": title(rejectedID),
             "submittedAt": now.addingTimeInterval(-9 * 86_400).timeIntervalSinceReferenceDate],
        ]
        suite.set(try? JSONSerialization.data(withJSONObject: pending), forKey: "com.feedzzie.sdk.pendingIdeas")
        suite.set([reviewID, rejectedID, publicID], forKey: "com.feedzzie.sdk.ownIdeaIDs")
    }

    /// The public one, as `GET /api/widget/ideas?ids=` lists it.
    static var publicIdea: [String: Any] {
        [
            "id": publicID,
            "title": title(publicID),
            "description": NSNull(),
            "status": "open",
            "vote_count": 58,
            "comment_count": 0,
            "created_at": ISO8601DateFormatter().string(from: Date().addingTimeInterval(-2 * 86_400)),
            "topic": NSNull(),
            "author_ref": "author-you",
        ]
    }
}
