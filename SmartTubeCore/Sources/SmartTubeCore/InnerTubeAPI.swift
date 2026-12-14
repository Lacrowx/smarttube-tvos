import Foundation
import Network
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - InnerTubeAPI
//
// Implements a subset of the unofficial YouTube InnerTube API used by
// the Android SmartTube client (MediaServiceCore). This layer replaces
// the Java-based youtubeapi module.
//
// References:
//   https://github.com/LuanRT/YouTube.js/blob/main/src/core/clients/Web.ts
//   https://github.com/TeamNewPipe/NewPipeExtractor

public actor InnerTubeAPI {

    // MARK: - Configuration

    let session: URLSession
    var visitorData: String?
    /// The `visitorData` the last VisionOS watch-page seed produced. While it still equals
    /// `visitorData`, VisionOS requests reuse that session instead of loading the page again.
    var visionOSSeededVisitorData: String?
    var authToken: String?
    /// Asked for a new token when a signed-in TV request comes back 401 (`setTokenRefresher`).
    var tokenRefresher: (@Sendable () async -> String?)?
    /// Selected Brand Account, sent as `X-Goog-Pageid` on authenticated requests.
    let activeChannel: ActiveChannel

    // MARK: - signatureTimestamp (STS)
    //
    // Player requests send `signatureTimestamp` inside
    // `playbackContext.contentPlaybackContext` to validate the current player JS
    // version. Without it, YouTube returns "The page needs to be reloaded" for
    // sign-in-required or age-restricted content even with a valid Bearer token.
    // The value comes from YouTube's homepage (`homepage`, cached for 1 hour).
    let homepage: YouTubeHomepage
    /// When the last homepage download for the STS failed; it is not retried for a while.
    var signatureTimestampFailedAt: Date?

    /// The comments continuation token of the latest `/next` responses, by video
    /// (`fetchComments` uses it instead of fetching `/next` again).
    var commentsTokens: [String: (token: String, fetchedAt: Date)] = [:]

    /// The current visitor data identifier (from the most recent InnerTube response). Tests read it.
    func currentVisitorData() -> String? { visitorData }

    // MARK: - Network path monitoring
    //
    // Resets `visitorData` when the network path changes (VPN connect/disconnect,
    // WiFi switch, cellular handover). A fresh visitorData is issued on the next
    // browse request and is tied to the new IP context, avoiding UNPLAYABLE responses
    // caused by session/IP mismatch after a network transition.
    nonisolated private let pathMonitor = NWPathMonitor()
    private var lastPathStatus: NWPath.Status?

    /// Request timeout for all InnerTube API calls (NW-4-FIX).
    /// Set to 30 s to fail fast on slow/throttled youtubei.googleapis.com requests.
    /// A request once hung for 2m48s when this was left at the OS default.
    static let requestTimeoutInterval: TimeInterval = 30

    public init(
        authToken: String? = nil,
        activeChannel: ActiveChannel = .shared
    ) {
        let config = URLSessionConfiguration.default
        // NW-4-FIX: 30 s request timeout. Slow/throttled youtubei.googleapis.com requests
        // previously hung for over 2 minutes because the OS default
        // (60 s) was too permissive. 30 s is a good balance between fast failure on truly
        // stuck requests and tolerance for temporarily slow cellular connections.
        config.timeoutIntervalForRequest = Self.requestTimeoutInterval
        config.timeoutIntervalForResource = 60
        // Offline: fail at once with an error instead of waiting out the resource timeout.
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
        self.homepage = .shared
        self.authToken = authToken
        self.activeChannel = activeChannel
        // Start observing network path changes so visitorData is cleared on network transitions.
        // Callbacks arrive on pathMonitor's private queue; actor re-entry via Task is safe.
        pathMonitor.pathUpdateHandler = { [weak self] path in
            Task { await self?.handlePathUpdate(path) }
        }
        pathMonitor.start(queue: .global(qos: .background))
    }

    /// Package-internal initializer for testing only.
    /// Accepts a custom `URLSession` so tests can inject a mock via `URLProtocol`.
    init(authToken: String?, session: URLSession, activeChannel: ActiveChannel = ActiveChannel()) {
        self.session = session
        self.homepage = YouTubeHomepage(session: session)
        self.authToken = authToken
        self.activeChannel = activeChannel
    }

    // MARK: - Private: Network path handler

    private func handlePathUpdate(_ path: NWPath) {
        // Only reset visitorData when transitioning between satisfied states
        // (e.g. VPN connect, WiFi switch). Ignore transient unsatisfied -> satisfied
        // on first start by comparing to the previously recorded status.
        let prev = lastPathStatus
        lastPathStatus = path.status
        guard path.status == .satisfied, prev == .satisfied else { return }
        visitorData = nil
        tubeLog.notice("visitorData cleared — network path changed (VPN/WiFi transition)")
    }

    // MARK: - Auth

    public func setAuthToken(_ token: String?) {
        tubeLog.notice("setAuthToken: \(token != nil ? "token present" : "nil", privacy: .public)")
        self.authToken = token
    }
}
