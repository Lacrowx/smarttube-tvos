import Foundation
import Network
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - InnerTubeAPI
//
// Subset of YouTube's unofficial InnerTube API. References:
//   https://github.com/LuanRT/YouTube.js/blob/main/src/core/clients/Web.ts
//   https://github.com/TeamNewPipe/NewPipeExtractor

public actor InnerTubeAPI {

    // MARK: - Configuration

    let session: URLSession
    /// The session of the Home feed, from its latest answer. The signed-in stats requests use it too.
    var homeVisitorData: String?
    /// The session of the signed-out player requests.
    var playerSession: WatchPageSession?
    /// The request for a new one, which everyone who needs it waits for.
    var playerSessionLoad: Task<Void, Never>?
    /// Goes up with each network change: a session loaded before one is tied to the old address.
    var networkChanges = 0
    var authToken: String?
    /// Asked for a new token when a signed-in TV request comes back 401 with the token it
    /// carried (`setTokenRefresher`).
    var tokenRefresher: (@Sendable (String) async -> String?)?
    /// Selected Brand Account, sent as `X-Goog-Pageid` on authenticated requests.
    let activeChannel: ActiveChannel
    /// The viewer's country, for answers that don't come from an account, which has its own.
    let region: String
    /// Where every request leaves its outcome.
    let journal: ResponseJournal

    // MARK: - IPv4 for bot-checked player requests (InnerTubeAPI+IPv4.swift)

    /// Gives the IPv4 session in the app; nil in tests, which set `ipv4Session` instead.
    let ipv4Relay: ConnectRelay?
    let ipv4Session: URLSession?
    /// Until then `/player` goes over IPv4 first: IPv6 was bot-checked and IPv4 was not.
    var ipv4PreferredUntil: Date?
    /// When YouTube last served a player request over IPv4.
    var ipv4ServedAt: Date?
    /// Until then `/player` isn't asked again over IPv4: IPv4 was bot-checked or unreachable too.
    var ipv4SkippedUntil: Date?
    /// Whether the network has an IPv6 route; without one a request already went over IPv4.
    var pathHasIPv6 = false
    /// Whether the network has an IPv4 route; without one the IPv4 retry can't connect.
    var pathHasIPv4 = false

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

    /// The player requests' session. Tests read it.
    func currentVisitorData() -> String? { playerSession?.visitorData }

    // MARK: - Network path monitoring
    //
    // Resets the sessions when the network path changes (VPN connect/disconnect,
    // WiFi switch, cellular handover). Fresh ones are issued on the next
    // requests and are tied to the new IP context, avoiding UNPLAYABLE responses
    // caused by session/IP mismatch after a network transition.
    nonisolated private let pathMonitor = NWPathMonitor()
    private var hadNetworkPath = false

    /// Request timeout for all InnerTube API calls: fail fast on slow or throttled youtubei.googleapis.com
    /// requests, which once hung for 2m48s at the OS default.
    static let requestTimeoutInterval: TimeInterval = 30

    public init(
        authToken: String? = nil,
        activeChannel: ActiveChannel = .shared,
        journal: ResponseJournal = .shared
    ) {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = Self.requestTimeoutInterval
        config.timeoutIntervalForResource = 60
        // Offline: fail at once with an error instead of waiting out the resource timeout.
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
        self.ipv4Relay = ConnectRelay(ipv4Only: true)
        self.ipv4Session = nil
        self.homepage = .shared
        self.authToken = authToken
        self.activeChannel = activeChannel
        self.region = LiveRegion.code(chosen: nil)
        self.journal = journal
        // Callbacks arrive on pathMonitor's private queue; actor re-entry via Task is safe.
        pathMonitor.pathUpdateHandler = { [weak self] path in
            Task {
                await self?.networkPathChanged(
                    isSatisfied: path.status == .satisfied, hasIPv6: path.supportsIPv6, hasIPv4: path.supportsIPv4)
            }
        }
        pathMonitor.start(queue: .global(qos: .background))
    }

    /// Package-internal initializer for testing only.
    /// Accepts a custom `URLSession` so tests can inject a mock via `URLProtocol`.
    init(
        authToken: String?, session: URLSession, activeChannel: ActiveChannel = ActiveChannel(),
        region: String = "US", ipv4Session: URLSession? = nil, journal: ResponseJournal = ResponseJournal(folder: nil)
    ) {
        self.session = session
        self.ipv4Relay = nil
        self.ipv4Session = ipv4Session
        self.pathHasIPv6 = ipv4Session != nil
        self.pathHasIPv4 = ipv4Session != nil
        self.homepage = YouTubeHomepage(session: session)
        self.authToken = authToken
        self.activeChannel = activeChannel
        self.region = region
        self.journal = journal
    }

    // MARK: - Private: Network path handler

    /// Internal (not private) for tests.
    func networkPathChanged(isSatisfied: Bool, hasIPv6: Bool, hasIPv4: Bool) {
        pathHasIPv6 = hasIPv6
        pathHasIPv4 = hasIPv4
        guard isSatisfied else { return }
        // Resets the sessions on every path after the first: a VPN or WiFi switch can go through
        // having no network at all.
        guard hadNetworkPath else {
            hadNetworkPath = true
            return
        }
        homeVisitorData = nil
        playerSession = nil
        playerSessionLoad = nil
        networkChanges += 1
        ipv4PreferredUntil = nil
        ipv4ServedAt = nil
        ipv4SkippedUntil = nil
        // Their connections belong to the old path, and requests would wait for them in vain.
        for relay in [ipv4Relay, .streams, .ipv4Streams] { relay?.reset() }
        tubeLog.notice("visitorData cleared — network path changed (VPN/WiFi transition)")
    }

    // MARK: - Auth

    public func setAuthToken(_ token: String?) {
        tubeLog.notice("setAuthToken: \(token != nil ? "token present" : "nil", privacy: .public)")
        // Home's session belongs to whoever was signed in.
        if (token == nil) != (authToken == nil) { homeVisitorData = nil }
        self.authToken = token
    }
}
