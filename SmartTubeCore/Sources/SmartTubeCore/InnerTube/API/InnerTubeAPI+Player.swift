import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Playback tracking

extension InnerTubeAPI {

    // MARK: - Playback Tracking (Watch History)

    /// Generates a Client Playback Nonce (CPN) — a random 16-character base64url string.
    /// YouTube uses this to attribute a view to an account and record it in watch history.
    /// Must be generated once per playback session and used in every tracking ping.
    public static func generateCPN() -> String {
        let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
        let chars = Array(alphabet)
        return String((0..<16).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }

    /// Fires `videostatsPlaybackUrl` to record the video start in the user's YouTube watch history.
    /// Must be called once when AVPlayerItem becomes `readyToPlay`.
    /// - Parameters:
    ///   - cpn: The Client Playback Nonce for this session (see `generateCPN()`).
    ///   - trackingURLs: Tracking URLs from the player response; the `ei`/`vm`/`of` session
    ///     params are extracted from them. Without those params the ping cannot be credited.
    ///   - lengthSeconds: Total video duration in seconds (`len`).
    ///   - startPosition: Playhead position (seconds) the watch record starts at (`cmt`).
    ///   - final: Marks the video as fully watched (`final=1`).
    public func reportPlaybackStarted(
        videoId: String,
        cpn: String,
        trackingURLs: PlaybackTrackingURLs?,
        lengthSeconds: TimeInterval,
        startPosition: TimeInterval,
        final: Bool = false
    ) async {
        guard let session = Self.trackingSession(from: trackingURLs) else {
            tubeLog.notice(
                "reportPlaybackStarted skipped — no ei/vm/of for \(videoId, privacy: .public) (ping would not be credited)"
            )
            return
        }
        var params: [String: String] = [
            "docid": videoId,
            "len": Self.formatSeconds(lengthSeconds),
            "cmt": Self.formatSeconds(startPosition),
            "cpn": cpn,
        ]
        if final { params["final"] = "1" }
        await pingStatsEndpoint(
            "playback", session: session, params: params, visitorData: trackingURLs?.visitorData)
        tubeLog.notice(
            "reportPlaybackStarted: videoId=\(videoId, privacy: .public) cpn=\(cpn.prefix(4), privacy: .public)… cmt=\(Int(startPosition))s final=\(final, privacy: .public)"
        )
    }

    /// Fires `videostatsWatchtimeUrl` to record a watched interval in the user's YouTube watch history.
    /// Must be preceded by `reportPlaybackStarted` — YouTube ignores standalone watchtime pings.
    /// - Parameters:
    ///   - cpn: The same Client Playback Nonce used in `reportPlaybackStarted`.
    ///   - trackingURLs: Tracking URLs from the player response (source of `ei`/`vm`/`of`).
    ///   - lengthSeconds: Total video duration in seconds (`len`).
    ///   - segmentStart: Playhead position (seconds) when the current play segment began (`st`).
    ///   - segmentEnd: Playhead position (seconds) when the current play segment ended (`et`/`cmt`).
    ///   - final: Marks the video as fully watched (`final=1`).
    public func reportWatchtime(
        videoId: String,
        cpn: String,
        trackingURLs: PlaybackTrackingURLs?,
        lengthSeconds: TimeInterval,
        segmentStart: TimeInterval,
        segmentEnd: TimeInterval,
        final: Bool = false
    ) async {
        guard let session = Self.trackingSession(from: trackingURLs) else {
            tubeLog.notice(
                "reportWatchtime skipped — no ei/vm/of for \(videoId, privacy: .public) (ping would not be credited)")
            return
        }
        var params: [String: String] = [
            "docid": videoId,
            "len": Self.formatSeconds(lengthSeconds),
            "st": Self.formatSeconds(segmentStart),
            "et": Self.formatSeconds(segmentEnd),
            "cmt": Self.formatSeconds(segmentEnd),
            "cpn": cpn,
        ]
        if final { params["final"] = "1" }
        await pingStatsEndpoint(
            "watchtime", session: session, params: params, visitorData: trackingURLs?.visitorData)
        tubeLog.notice(
            "reportWatchtime: videoId=\(videoId, privacy: .public) st=\(Int(segmentStart))s et=\(Int(segmentEnd))s final=\(final, privacy: .public)"
        )
    }

    /// Fetches account-bound playback tracking URLs with a signed-in TV-client `/player`
    /// request (youtubei.googleapis.com, Bearer — like every other signed-in TV call). The
    /// stream requests are signed out, and YouTube credits stats pings only with the
    /// `ei`/`vm`/`of` params of a signed-in response: pings with signed-out params get a 200
    /// and are dropped. Measured on an Apple TV on 2026-12-14: with these params the video
    /// reached the account's watch history within 15 s. The WEB client on www.youtube.com
    /// (used before) rejects the TV sign-in with HTTP 400.
    ///
    /// Called in parallel with the primary player fetch; only the tracking URLs are kept.
    public func fetchAuthenticatedTrackingURLs(videoId: String) async -> PlaybackTrackingURLs? {
        guard authToken != nil else {
            return nil
        }
        do {
            let sts = await fetchSignatureTimestampIfNeeded()
            let visitorData = homeVisitorData
            let body = playerBody(
                .tv, videoId: videoId, visitorData: visitorData, wantsHTML5: true, signatureTimestamp: sts)
            // The caller cancels this when the player request finds the network blocked;
            // don't send the /player request after that.
            try Task.checkCancellation()
            let data = try await send(profile: .tv, endpoint: "player", body: body)
            guard var tracking = PlayerAnswer(data).trackingURLs else {
                tubeLog.notice(
                    "fetchAuthenticatedTrackingURLs: no tracking data in TV player response for \(videoId, privacy: .public)"
                )
                return nil
            }
            tubeLog.notice(
                "fetchAuthenticatedTrackingURLs: account-bound URLs obtained for \(videoId, privacy: .public)")
            tracking.visitorData = visitorData
            return tracking
        } catch {
            tubeLog.error(
                "fetchAuthenticatedTrackingURLs failed for \(videoId, privacy: .public): \(error, privacy: .public)")
            return nil
        }
    }

    // MARK: - Tracking URL helpers

    /// Account-bound session params YouTube mints into the `playbackTracking` URLs.
    /// Without all three the stats server silently drops the ping (Android bails out too).
    struct TrackingSession: Sendable {
        let eventId: String
        let visitorMonitoring: String
        let ofParam: String
        let playlistId: String?
    }

    /// Extracts `ei`/`vm`/`of`/`plid` from the watchtime tracking URL.
    /// Mirrors Android's `VideoInfo.parseTrackingParams`.
    static func trackingSession(from urls: PlaybackTrackingURLs?) -> TrackingSession? {
        guard let urls,
            let items = URLComponents(url: urls.watchtimeURL, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let ei = value("ei"), let vm = value("vm"), let of = value("of") else { return nil }
        return TrackingSession(eventId: ei, visitorMonitoring: vm, ofParam: of, playlistId: value("plid"))
    }

    /// `query` with "+" encoded: `URLComponents.queryItems` leaves it as is, and the server
    /// reads it as a space.
    static func encodingPlus(_ query: String) -> String {
        query.replacingOccurrences(of: "+", with: "%2B")
    }

    static func formatSeconds(_ seconds: TimeInterval) -> String {
        String(format: "%.3f", max(0, seconds))
    }

    /// The URL of a YouTube stats ping, always against `www.youtube.com`.
    ///
    /// The `baseUrl` in `playbackTracking` frequently points at `s.youtube.com`, which is
    /// widely blocked and — more importantly — is not the host Android authenticates against.
    /// Android's OkHttp interceptor only attaches the Bearer token and `X-Goog-Visitor-Id`
    /// to URLs prefixed `https://www.youtube.com/api/stats/`, so rebuilding the URL is what
    /// makes the ping account-attributable in the first place.
    static func statsURL(_ endpoint: String, session: TrackingSession, params: [String: String]) -> URL? {
        var comps = URLComponents(string: "https://www.youtube.com/api/stats/\(endpoint)")!
        var items = [
            URLQueryItem(name: "ns", value: "yt"),
            URLQueryItem(name: "ver", value: "2"),
        ]
        items += params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        items += [
            URLQueryItem(name: "ei", value: session.eventId),
            URLQueryItem(name: "vm", value: session.visitorMonitoring),
            URLQueryItem(name: "of", value: session.ofParam),
        ]
        if let plid = session.playlistId {
            items.append(URLQueryItem(name: "plid", value: plid))
        }
        comps.queryItems = items
        comps.percentEncodedQuery = comps.percentEncodedQuery.map(Self.encodingPlus)
        return comps.url
    }

    private func pingStatsEndpoint(
        _ endpoint: String,
        session: TrackingSession,
        params: [String: String],
        visitorData: String?
    ) async {
        guard let url = Self.statsURL(endpoint, session: session, params: params) else {
            tubeLog.error("pingStatsEndpoint: failed to build URL for \(endpoint, privacy: .public)")
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(InnerTubeClients.iOS.userAgent, forHTTPHeaderField: "User-Agent")
        // The same auth as the tracking-URL request.
        if let token = authToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            activeChannel.apply(to: &request)
        }
        if let visitorData = visitorData ?? homeVisitorData {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
        await sendTrackingRequest(request, url: url)
    }

    /// Fires the prepared stats request, logging the response body and retrying once
    /// on transient failures. The stats server answers 200 for both credited and
    /// silently-dropped pings, so the body is the only attribution signal available.
    private func sendTrackingRequest(_ request: URLRequest, url: URL) async {
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                tubeLog.warning(
                    "trackingPing: HTTP \(http.statusCode) for \(url.absoluteString.prefix(120), privacy: .public)")
            } else {
                let bodyPreview =
                    String(data: data.prefix(200), encoding: .utf8)?
                    .replacingOccurrences(of: "\n", with: " ")
                    ?? "(non-utf8 \(data.count) bytes)"
                tubeLog.notice(
                    "trackingPing: ok — body=\(bodyPreview, privacy: .public) for \(url.absoluteString.prefix(120), privacy: .public)"
                )
            }
        } catch is CancellationError {
            // Task was cancelled (user navigated away) — expected, do not retry.
        } catch {
            tubeLog.warning(
                "trackingPing: transient error (\(error.localizedDescription, privacy: .public)) — retrying once")
            do {
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    tubeLog.error(
                        "trackingPing: retry HTTP \(http.statusCode) for \(url.absoluteString.prefix(120), privacy: .public)"
                    )
                } else {
                    let bodyPreview =
                        String(data: data.prefix(200), encoding: .utf8)?
                        .replacingOccurrences(of: "\n", with: " ")
                        ?? "(non-utf8 \(data.count) bytes)"
                    tubeLog.notice(
                        "trackingPing: retry ok — body=\(bodyPreview, privacy: .public) for \(url.absoluteString.prefix(120), privacy: .public)"
                    )
                }
            } catch {
                tubeLog.error("trackingPing: retry also failed — \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
