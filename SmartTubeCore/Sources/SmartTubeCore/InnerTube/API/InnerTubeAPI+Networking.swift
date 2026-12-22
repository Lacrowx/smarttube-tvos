import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

/// Extracts the visitor identifier embedded in a YouTube watch page.
/// YouTube currently emits either the uppercase ytcfg key or lower-camel JSON key.
func extractYouTubeVisitorData(from html: String) -> String? {
    let patterns = [
        #"\"VISITOR_DATA\"\s*:\s*\"([^\"]+)\""#,
        #"\"visitorData\"\s*:\s*\"([^\"]+)\""#,
    ]
    for pattern in patterns {
        guard let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(
                in: html, range: NSRange(html.startIndex..., in: html)
            ),
            let range = Range(match.range(at: 1), in: html)
        else { continue }
        let encodedValue = String(html[range])
        let quotedJSON = Data("\"\(encodedValue)\"".utf8)
        let value =
            (try? JSONDecoder().decode(String.self, from: quotedJSON))
            ?? encodedValue.replacingOccurrences(of: #"\u003d"#, with: "=")
        if !value.isEmpty { return value }
    }
    return nil
}

// MARK: - Networking

extension InnerTubeAPI {

    // MARK: - YouTube webpage session seeding

    /// The same anonymous YouTube session that current yt-dlp creates
    /// before its JS-less VisionOS player request. The watch-page response seeds
    /// youtube.com cookies and exposes visitorData required to avoid false
    /// `LOGIN_REQUIRED` bot-detection responses on otherwise public videos.
    func seededWatchPageSession(videoId: String) async -> WatchPageSession? {
        guard let html = try? await loadWatchPage(videoId: videoId) else { return nil }
        guard let value = extractYouTubeVisitorData(from: html) else {
            tubeLog.notice("player session: watch page loaded without visitorData")
            return nil
        }
        tubeLog.notice("player session seeded (visitorData len=\(value.count, privacy: .public))")
        return WatchPageSession(visitorData: value)
    }

    /// The anonymous watch page for `videoId`, with the consent cookie.
    func loadWatchPage(videoId: String) async throws -> String {
        var components = URLComponents(string: "https://www.youtube.com/watch")!
        components.queryItems = [
            URLQueryItem(name: "v", value: videoId),
            URLQueryItem(name: "bpctr", value: "9999999999"),
            URLQueryItem(name: "has_verified", value: "1"),
        ]
        guard let url = components.url else { throw APIError.invalidURL("watch") }
        YouTubeHomepage.setConsentCookie()

        var request = URLRequest(
            url: url, cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 15)
        request.setValue(InnerTubeClients.WebSafari.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), let html = String(data: data, encoding: .utf8) else {
            throw APIError.httpError(status)
        }
        return html
    }

    // MARK: - Body builders

    func makeBody(
        client profile: ClientProfile, continuationToken: String? = nil, visitorData: String? = nil,
        region: String? = nil
    ) -> [String: Any] {
        var body: [String: Any] = [
            "context": Self.context(of: profile, visitorData: visitorData, region: region, utcOffsetMinutes: 0)
        ]
        if let token = continuationToken {
            body["continuation"] = token
        }
        return body
    }

    /// The profile's context in the session `visitorData`, which YouTube reads only from the client, and
    /// for `region` instead of the profile's. Without `utcOffsetMinutes` YouTube writes the start of an
    /// upcoming video in US Pacific time; `TextFormats.scheduledDate` reads it as UTC.
    private static func context(
        of profile: ClientProfile, visitorData: String?, region: String? = nil, utcOffsetMinutes: Int? = nil
    ) -> [String: Any] {
        var context = profile.context
        guard var client = context["client"] as? [String: Any] else { return context }
        if let visitorData { client["visitorData"] = visitorData }
        if let region { client["gl"] = region }
        if let utcOffsetMinutes { client["utcOffsetMinutes"] = utcOffsetMinutes }
        context["client"] = client
        return context
    }

    /// A `/player` body: the profile's context (with `visitorData` in its client), the video, the content checks, and — when `wantsHTML5` —
    /// `playbackContext.contentPlaybackContext` with `html5Preference` and the
    /// `signatureTimestamp` when known.
    func playerBody(
        _ profile: ClientProfile, videoId: String, visitorData: String? = nil, wantsHTML5: Bool = false,
        signatureTimestamp: Int? = nil
    ) -> [String: Any] {
        var body: [String: Any] = [
            "context": Self.context(of: profile, visitorData: visitorData), "videoId": videoId, "racyCheckOk": true,
            "contentCheckOk": true,
        ]
        if wantsHTML5 {
            var playback: [String: Any] = ["html5Preference": "HTML5_PREF_WANTS"]
            if let signatureTimestamp { playback["signatureTimestamp"] = signatureTimestamp }
            body["playbackContext"] = ["contentPlaybackContext": playback]
        }
        return body
    }

    // MARK: - Transport

    /// Sends `body` to `endpoint` as `profile`'s client and returns the JSON response.
    /// A 401 on a request that carried the TV sign-in asks `tokenRefresher` for a new token
    /// and retries once with it.
    func send(
        profile: ClientProfile, endpoint: String, body: [String: Any], visitorData: String? = nil
    ) async throws -> sending [String: Any] {
        try await sendRecorded(profile: profile, endpoint: endpoint, body: body, visitorData: visitorData).json
    }

    /// A JSON answer and its entry in the journal.
    struct Answer {
        let json: [String: Any]
        let entry: Int
    }

    /// `send`, for a caller that tells the journal what its parser made of the answer (`parsedFeed`).
    func sendRecorded(
        profile: ClientProfile, endpoint: String, body: [String: Any], visitorData: String? = nil
    ) async throws -> sending Answer {
        let token: String?
        switch profile.auth {
        case .none: token = nil
        case .required:
            guard let authToken else { throw APIError.notAuthenticated }
            token = authToken
        }
        let bodyData = try JSONSerialization.data(withJSONObject: body)
        do {
            return try await sendOnce(
                profile: profile, endpoint: endpoint, body: bodyData, token: token, visitorData: visitorData)
        } catch APIError.httpError(401) where token != nil {
            guard let rejected = token, let fresh = await replaceToken(rejected) else {
                throw APIError.httpError(401)
            }
            tubeLog.notice(
                "/\(endpoint, privacy: .public) [\(profile.label, privacy: .public)] 401 — retrying once with a refreshed token"
            )
            return try await sendOnce(
                profile: profile, endpoint: endpoint, body: bodyData, token: fresh, visitorData: visitorData)
        }
    }

    /// A new token for the `rejected` one. nil without one, or when the account was signed out or
    /// changed while the refresh ran.
    func replaceToken(_ rejected: String) async -> String? {
        guard let fresh = await tokenRefresher?(rejected), authToken == rejected || authToken == fresh else {
            return nil
        }
        authToken = fresh
        return fresh
    }

    /// The request `send` makes: the profile's host, key (unless signed in) and headers, the
    /// `visitorData` header when the profile sends one, and the Bearer token with the
    /// selected Brand Account.
    func makeRequest(
        profile: ClientProfile, endpoint: String, body: Data, token: String?, visitorData: String? = nil
    ) throws -> URLRequest {
        guard
            var comps = URLComponents(
                url: profile.baseURL.appendingPathComponent(endpoint), resolvingAgainstBaseURL: false)
        else { throw APIError.invalidURL(endpoint) }
        var query: [URLQueryItem] = []
        if token == nil, let key = profile.apiKey { query.append(URLQueryItem(name: "key", value: key)) }
        if profile.compactResponse { query.append(URLQueryItem(name: "prettyPrint", value: "false")) }
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else { throw APIError.invalidURL(endpoint) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (field, value) in profile.headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        if profile.sendsVisitorIdHeader, let visitorData {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            activeChannel.apply(to: &request)
        }
        request.httpBody = body
        return request
    }

    private func sendOnce(
        profile: ClientProfile, endpoint: String, body: Data, token: String?, visitorData: String?
    ) async throws -> sending Answer {
        let request = try makeRequest(
            profile: profile, endpoint: endpoint, body: body, token: token, visitorData: visitorData)
        let label = "\(LoadGeneration.logPrefix)/\(endpoint) [\(profile.label)]"
        let call = journal.call(endpoint, client: profile.label)
        tubeLog.notice("POST \(label, privacy: .public) auth=\(token != nil ? "yes" : "no", privacy: .public)")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transportData(for: request)
        } catch {
            call.failed(error)
            throw error
        }
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(statusCode) else {
            tubeLog.error("❌ HTTP \(statusCode, privacy: .public) for \(label, privacy: .public)")
            call.answered(status: statusCode, body: data)
            throw APIError.httpError(statusCode)
        }
        guard let json = try? await Self.decodeObject(data) else {
            call.answered(status: statusCode, body: data, problem: .unreadable("not a JSON object"))
            tubeLog.error("❌ Non-dictionary JSON root for \(label, privacy: .public)")
            throw APIError.decodingError("Root JSON is not a dictionary")
        }
        if let error = json["error"] as? [String: Any] {
            let message = String(describing: error["message"] ?? error)
            tubeLog.error("❌ API error in \(label, privacy: .public): \(message, privacy: .public)")
            // Recorded, not thrown yet: first to see whether YouTube also sends it next to usable data.
            return Answer(
                json: json, entry: call.answered(status: statusCode, body: data, problem: .apiError(message)))
        }
        tubeLog.notice(
            "✅ \(label, privacy: .public) HTTP \(statusCode, privacy: .public) keys: \(Array(json.keys.prefix(6)), privacy: .public)"
        )
        return Answer(json: json, entry: call.answered(status: statusCode, body: data))
    }

    // MARK: - Off the actor

    // `async` is what moves these two off the actor; they have nothing to await.
    // swiftlint:disable async_without_await

    /// Decodes a JSON object off the actor, so a large response doesn't hold up the actor's
    /// other requests. nil when the root is not an object.
    static func decodeObject(_ data: Data) async throws -> sending [String: Any]? {
        try JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// Runs `parse` off the actor, so parsing one response doesn't hold up the actor's other
    /// requests (Home loads several feeds at once, and `/player` waits behind them).
    nonisolated func parsed<T: Sendable>(
        _ json: sending [String: Any], _ parse: @Sendable ([String: Any]) throws -> T
    ) async throws -> T {
        try parse(json)
    }

    /// `parsed` for a feed. An answer that holds `items` while `parse` finds none, or can't read
    /// it, is reported to the journal: otherwise it looks like an empty feed. So are videos in a
    /// form the app doesn't know (`reportItems`).
    nonisolated func parsedFeed<T: Sendable>(
        _ answer: sending Answer, of items: FeedItems, isEmpty: @Sendable (T) -> Bool,
        _ parse: @Sendable ([String: Any]) throws -> T
    ) async throws -> T {
        let feed: T
        do {
            feed = try parse(answer.json)
        } catch {
            journal.report(.unreadable(String(describing: error)), for: answer.entry)
            throw error
        }
        let missed = isEmpty(feed) ? items.count(in: answer.json) : 0
        if missed > 0 {
            let problem = ResponseJournal.Problem.gaveNothing(missed)
            tubeLog.error("❌ answer \(answer.entry, privacy: .public) \(problem.description, privacy: .public)")
            journal.report(problem, for: answer.entry)
        } else if items == .videos {
            reportItems(in: answer.json, entry: answer.entry)
        }
        return feed
    }

    // swiftlint:enable async_without_await

    /// Logs what the app understands of the videos in an answer, and tells the journal what it doesn't.
    nonisolated func reportItems(in json: [String: Any], entry: Int) {
        let report = ParseReport(of: JSONNode(json))
        tubeLog.notice("answer \(entry, privacy: .public): \(report.description, privacy: .public)")
        if let what = report.notUnderstood { journal.report(.notUnderstood(what), for: entry) }
    }
}
