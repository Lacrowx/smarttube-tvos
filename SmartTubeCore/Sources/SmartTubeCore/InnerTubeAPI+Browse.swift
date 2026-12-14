import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Browse endpoints

extension InnerTubeAPI {

    // MARK: - Visitor data helper

    /// `responseContext.visitorData` of a browse response, if any.
    static func responseVisitorData(_ response: [String: Any]) -> String? {
        guard let ctx = response["responseContext"] as? [String: Any],
            let vd = ctx["visitorData"] as? String, !vd.isEmpty
        else { return nil }
        return vd
    }

    /// Stores a browse response's `visitorData` (`responseVisitorData`). The stored token is
    /// included in subsequent home-feed requests so YouTube can tailor recommendations to this
    /// specific device/session.
    func updateVisitorData(_ value: String?) {
        guard let value else { return }
        visitorData = value
    }

    // MARK: - Home

    /// Fetches the home feed.
    /// When authenticated, uses TVHTML5 on youtubei.googleapis.com for a personalised feed.
    /// When unauthenticated, uses the WEB client on www.youtube.com for the default feed.
    public func fetchHome(continuationToken: String? = nil) async throws -> VideoGroup {
        let isAuth = authToken != nil
        var body = makeBody(
            client: isAuth ? .tv : .web,
            continuationToken: continuationToken,
            includeVisitorData: true)
        if continuationToken == nil {
            body["browseId"] = "FEwhat_to_watch"
        }
        let data =
            isAuth
            ? try await send(profile: .tv, endpoint: "browse", body: body)
            : try await send(profile: .web, endpoint: "browse", body: body)
        updateVisitorData(Self.responseVisitorData(data))
        return try await parsed(data) {
            try self.parseVideoGroup(from: $0, title: BrowseSection.SectionType.home.defaultTitle)
        }
    }

    /// Fetches the home feed as multiple named shelves (TYPE_ROW in Android).
    /// Returns one VideoGroup per shelf; each has layout == .row.
    /// Falls back to a single flat VideoGroup if no shelves are found.
    public func fetchHomeRows(continuationToken: String? = nil) async throws -> [VideoGroup] {
        let isAuth = authToken != nil
        var body = makeBody(
            client: isAuth ? .tv : .web,
            continuationToken: continuationToken,
            includeVisitorData: true)
        if continuationToken == nil {
            body["browseId"] = "FEwhat_to_watch"
        }
        let data =
            isAuth
            ? try await send(profile: .tv, endpoint: "browse", body: body)
            : try await send(profile: .web, endpoint: "browse", body: body)
        updateVisitorData(Self.responseVisitorData(data))
        let rows = try await parsed(data) { self.parseVideoGroupRows(from: $0) }
        tubeLog.notice("fetchHomeRows → \(rows.count, privacy: .public) shelves")
        let rowShortsDetail = rows.map { row -> String in
            let s = row.videos.filter { $0.isShort }.count
            return "'\(row.title ?? "?")': \(s)/\(row.videos.count) shorts"
        }.joined(separator: ", ")
        tubeLog.notice("fetchHomeRows shelf detail: [\(rowShortsDetail, privacy: .public)]")
        return rows
    }

    // MARK: - Subscriptions

    /// Fetches subscriptions feed (requires auth).
    /// Uses TVHTML5 client on youtubei.googleapis.com — the only endpoint that accepts
    /// the OAuth token issued by the TV device-code flow.
    public func fetchSubscriptions(continuationToken: String? = nil) async throws -> VideoGroup {
        var body = makeBody(client: .tv, continuationToken: continuationToken)
        if continuationToken == nil {
            body["browseId"] = "FEsubscriptions"
        }
        let data = try await send(profile: .tv, endpoint: "browse", body: body)
        let group = try await parsed(data) { try self.parseVideoGroup(from: $0, title: "Subscriptions") }
        // Preserve the API's arrival order — YouTube returns tiles in the order
        // it considers most relevant. Sorting by date re-inserts new pages'
        // videos between existing ones instead of appending them.
        return group
    }

    /// Fetches the list of channels the authenticated user subscribes to (requires auth).
    ///
    /// Strategy:
    ///  1. `/guide` endpoint with TV client + auth — returns the TV sidebar guide which
    ///     includes every subscribed channel with avatar thumbnail URLs via guideEntryRenderer.
    ///  2. If that yields no channels, fall back to parsing unique channels from the
    ///     TVHTML5 video-tile subscription feed (channel IDs + names, no avatars).
    public func fetchSubscribedChannels() async throws -> [Channel] {
        // Primary: TV guide sidebar — includes subscribed channels with avatar thumbnails
        let guideBody = makeBody(client: .tv)
        let guideData = try await send(profile: .tv, endpoint: "guide", body: guideBody)
        let guideKeys = Array(guideData.keys.sorted().prefix(8))
        tubeLog.notice("fetchSubscribedChannels guide top-level keys: \(guideKeys, privacy: .public)")
        let guideChannels = try await parsed(guideData) { self.parseGuideChannels(from: $0) }
        tubeLog.notice("fetchSubscribedChannels guide → \(guideChannels.count, privacy: .public) channels")
        if !guideChannels.isEmpty { return guideChannels }

        // Fallback: TV subscription video-tile feed — extract unique channels (no avatars)
        tubeLog.notice("fetchSubscribedChannels: guide returned 0 — falling back to video tile parse")
        var tvBody = makeBody(client: .tv)
        tvBody["browseId"] = "FEsubscriptions"
        let tvData = try await send(profile: .tv, endpoint: "browse", body: tvBody)
        return try await parsed(tvData) { self.parseSubscribedChannels(from: $0) }
    }

    /// Fetches watch history (requires auth).
    public func fetchHistory(continuationToken: String? = nil) async throws -> VideoGroup {
        var body = makeBody(client: .tv, continuationToken: continuationToken)
        if continuationToken == nil {
            body["browseId"] = "FEhistory"
        }
        let data = try await send(profile: .tv, endpoint: "browse", body: body)
        return try await parsed(data) { try self.parseVideoGroup(from: $0, title: "History") }
    }

    // MARK: - Search

    public func search(
        query: String,
        continuationToken: String? = nil,
        filter: SearchFilter = .default
    ) async throws -> VideoGroup {
        var body = makeBody(client: .web, continuationToken: continuationToken)
        if continuationToken == nil {
            body["query"] = query
            if let params = filter.encodedParams() {
                body["params"] = params
            }
        }
        let data = try await send(profile: .web, endpoint: "search", body: body)
        return try await parsed(data) { try self.parseVideoGroup(from: $0, title: "Search: \(query)") }
    }

    public func fetchSearchSuggestions(query: String) async throws -> [String] {
        guard var components = URLComponents(string: "https://suggestqueries-clients6.youtube.com/complete/search")
        else {
            return []
        }
        components.queryItems = [
            URLQueryItem(name: "client", value: "youtube"),
            URLQueryItem(name: "ds", value: "yt"),
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "callback", value: ""),
        ]
        guard let url = components.url else { return [] }
        tubeLog.debug("[Suggestions] fetching for \(query, privacy: .private)")
        let (data, response) = try await session.data(from: url)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        tubeLog.debug("[Suggestions] HTTP \(statusCode, privacy: .public), \(data.count, privacy: .public) bytes")
        // Response format: [query, [[suggestion, 0, []], ...], ...]
        guard let raw = String(data: data, encoding: .utf8) else {
            tubeLog.error("[Suggestions] response is not UTF-8")
            return []
        }
        tubeLog.debug("[Suggestions] raw prefix: \(raw.prefix(120), privacy: .private)")
        // Extract the outermost JSON array — works regardless of callback wrapper name
        guard let arrayStart = raw.firstIndex(of: "["),
            let arrayEnd = raw.lastIndex(of: "]")
        else {
            tubeLog.error("[Suggestions] no JSON array in the response")
            return []
        }
        let jsonString = String(raw[arrayStart...arrayEnd])
        tubeLog.debug("[Suggestions] JSON prefix: \(jsonString.prefix(120), privacy: .private)")
        guard let jsonData = jsonString.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: jsonData) as? [Any]
        else {
            tubeLog.error("[Suggestions] JSON parse failed")
            return []
        }
        guard let suggestions = json[safe: 1] as? [[Any]] else {
            tubeLog.error("[Suggestions] unexpected JSON shape")
            return []
        }
        let results = suggestions.compactMap { $0[safe: 0] as? String }
        tubeLog.debug("[Suggestions] parsed \(results.count, privacy: .public)")
        return results
    }

    // MARK: - Shorts

    public func fetchShorts() async throws -> VideoGroup {
        // NOTE (2026-05-24): Strategies 1–3 (FEshorts via postTV, postTVCategory, WEB)
        // were removed because YouTube deprecated the FEshorts browseId — all three
        // returned HTTP 400 on every client (TV+auth, TV-category, WEB). Confirmed via
        // log analysis: the home browse with the same token/version succeeds (200), so
        // it is specifically FEshorts that YouTube no longer accepts, not a client version
        // or auth issue. yt-dlp (2026.03.17) does not use FEshorts at all and does not
        // support the Shorts homepage feed. Search is the only working path right now.
        // TODO: re-add a FEshorts attempt if YouTube re-enables it, or find a replacement
        // browseId/params that yields a Shorts feed.

        // Search "#shorts" with the YouTube Shorts duration filter (EgIYAQ== / sp=EgIYAQ%3D%3D).
        // WEB client videoRenderer items in search results rarely carry reelWatchEndpoint or
        // the SHORTS overlay style, so parseVideoRenderer leaves isShort=false for most of them
        // even though they are genuine Shorts. Since the duration:short filter guarantees
        // every result is ≤ 4 min and we searched for "#shorts", we treat any video that fits
        // `ShortsLength` as a Short and override isShort in-place (`shortsFromSearch`).
        let shortsFilter = SearchFilter(duration: .short)
        let searchGroup = try await search(query: "#shorts", filter: shortsFilter)
        let (shorts, dropped) = Self.shortsFromSearch(searchGroup.videos, label: "fetchShorts")
        tubeLog.notice(
            "fetchShorts search → \(searchGroup.videos.count, privacy: .public) total, \(shorts.count, privacy: .public) kept as shorts (\(dropped.count, privacy: .public) dropped), token=\(searchGroup.nextPageToken.map { String($0.prefix(16)) + "\u{2026}" } ?? "nil", privacy: .public)"
        )
        return VideoGroup(
            title: "Shorts", videos: shorts,
            nextPageToken: searchGroup.nextPageToken.map { Self.shortsSearchTokenPrefix + $0 })
    }

    /// Splits "#shorts" search results into Shorts and the rest. Videos the parser flagged
    /// (shortsLockupViewModel sets isShort directly, with no duration) are kept, and so is any
    /// unflagged video that fits `ShortsLength`, which is then flagged; unknown length is not.
    static func shortsFromSearch(_ videos: [Video], label: String) -> (shorts: [Video], dropped: [Video]) {
        var (shorts, dropped): ([Video], [Video]) = ([], [])
        for var video in videos {
            if video.isShort || ShortsLength.fits(video.duration, unknown: false) {
                video.isShort = true
                shorts.append(video)
            } else {
                dropped.append(video)
                tubeLog.notice(
                    "\(label, privacy: .public) DROPPED: id=\(video.id, privacy: .public) dur=\(video.duration.map { "\($0)" } ?? "nil", privacy: .public) title=\(video.title.prefix(40), privacy: .public)"
                )
            }
        }
        return (shorts, dropped)
    }

    /// The next page of `fetchShorts`: its tokens are "#shorts" search continuations tagged
    /// with `shortsSearchTokenPrefix`. A token without the tag is sent to search as it is.
    public func fetchShortsMore(continuationToken: String) async throws -> VideoGroup {
        let prefix = Self.shortsSearchTokenPrefix
        let rawToken =
            continuationToken.hasPrefix(prefix) ? String(continuationToken.dropFirst(prefix.count)) : continuationToken
        tubeLog.notice("fetchShortsMore token=\(rawToken.prefix(16), privacy: .public)…")
        let group = try await search(query: "#shorts", continuationToken: rawToken)
        let (shorts, dropped) = Self.shortsFromSearch(group.videos, label: "fetchShortsMore")
        tubeLog.notice(
            "fetchShortsMore search → \(group.videos.count, privacy: .public) total, \(shorts.count, privacy: .public) kept (\(dropped.count, privacy: .public) dropped), nextToken=\(group.nextPageToken != nil ? "yes" : "no", privacy: .public)"
        )
        return VideoGroup(title: "Shorts", videos: shorts, nextPageToken: group.nextPageToken.map { prefix + $0 })
    }

    /// Tags the Shorts feed's search continuations.
    static let shortsSearchTokenPrefix = "srch:"

    // MARK: - Category sections

    public func fetchMusic() async throws -> VideoGroup {
        do {
            // FEmusic_home is the TVHTML5 browse ID for the music category page.
            var body = makeBody(client: .tv)
            body["browseId"] = "FEmusic_home"
            let data = try await send(profile: .tvCategory, endpoint: "browse", body: body)
            let group = try parseVideoGroup(from: data, title: "Music")
            if !group.videos.isEmpty { return group }
        } catch {
            tubeLog.notice("fetchMusic browse failed, falling back to search: \(error, privacy: .public)")
        }
        return try await search(query: "music")
    }

    public func fetchGaming() async throws -> VideoGroup {
        do {
            // FEgaming requires TVHTML5 context on www.youtube.com (not googleapis.com).
            var body = makeBody(client: .tv)
            body["browseId"] = "FEgaming"
            let data = try await send(profile: .tvCategory, endpoint: "browse", body: body)
            let group = try parseVideoGroup(from: data, title: "Gaming")
            if !group.videos.isEmpty { return group }
        } catch {
            tubeLog.notice("fetchGaming browse failed, falling back to search: \(error, privacy: .public)")
        }
        return try await search(query: "gaming")
    }

    public func fetchNews() async throws -> VideoGroup {
        // FEnews is not a valid InnerTube browse ID — use search directly.
        return try await search(query: "news today")
    }

    public func fetchLive() async throws -> VideoGroup {
        do {
            var body = makeBody(client: .tv)
            body["browseId"] = "FElive_home"
            let data = try await send(profile: .tvCategory, endpoint: "browse", body: body)
            let group = try parseVideoGroup(from: data, title: "Live")
            if !group.videos.isEmpty { return group }
        } catch {
            tubeLog.notice("fetchLive browse failed, falling back to search: \(error, privacy: .public)")
        }
        return try await search(query: "live stream")
    }

    public func fetchSports() async throws -> VideoGroup {
        do {
            // FEsportsau is the known TVHTML5 browse ID for the sports category.
            var body = makeBody(client: .tv)
            body["browseId"] = "FEsportsau"
            let data = try await send(profile: .tvCategory, endpoint: "browse", body: body)
            let group = try parseVideoGroup(from: data, title: "Sports")
            if !group.videos.isEmpty { return group }
        } catch {
            tubeLog.notice("fetchSports browse failed, falling back to search: \(error, privacy: .public)")
        }
        return try await search(query: "sports")
    }
}
