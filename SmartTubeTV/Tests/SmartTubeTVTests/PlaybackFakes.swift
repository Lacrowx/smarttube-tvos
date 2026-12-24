import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - Fakes for loading videos in PlaybackViewModel without a network

/// Answers the player's requests from canned results and records each one as
/// "<request> <video id or query>" (e.g. "iOS v1", "VisionOS v1", "search Title").
/// A request can be held until the test releases it, to look at the player mid-load.
actor FakePlaybackAPI: InnerTubeAPIProtocol {
    enum Client: String {
        case iOS, visionOS = "VisionOS", iOSGoogleApp = "iOSGoogleApp", iOSProducer = "iOSProducer"
        case androidVR = "AndroidVR", android = "Android", tvSignIn = "TVSignIn"
        case tvDowngraded = "TVDowngraded", androidGoogleApp, tvSamsungSABR

        init(_ client: PlayerClient) {
            switch client {
            case .iOS: self = .iOS
            case .visionOS: self = .visionOS
            case .iOSGoogleApp: self = .iOSGoogleApp
            case .iOSProducer: self = .iOSProducer
            case .androidGoogleApp: self = .androidGoogleApp
            case .androidVR: self = .androidVR
            case .android: self = .android
            case .tvSamsung: self = .tvSignIn
            case .tvDowngraded: self = .tvDowngraded
            case .tvSamsungSABR: self = .tvSamsungSABR
            }
        }
    }

    private(set) var requests: [String] = []
    private var answers: [String: Result<PlayerInfo, any Error>] = [:]
    private var isOnlyOverIPv4: @Sendable (URL) -> Bool = { _ in false }
    private var searchVideos: [Video] = []
    private var watchPageEndCards: [EndCard] = []
    private var nextInfo: NextInfo?
    private var channels: [String: Channel] = [:]
    private var heldKeys: Set<String> = []
    private var held: [String: CheckedContinuation<Void, Never>] = [:]
    private var arrivalWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    /// What `client` answers, for one video or (without `videoId`) for every video.
    func answer(_ client: Client, for videoId: String? = nil, with result: Result<PlayerInfo, any Error>) {
        answers[[client.rawValue, videoId].compactMap { $0 }.joined(separator: " ")] = result
    }

    /// The streams AVPlayer can't load itself.
    func onlyOverIPv4(_ streams: @escaping @Sendable (URL) -> Bool) { isOnlyOverIPv4 = streams }

    func answerSearch(with videos: [Video]) { searchVideos = videos }

    func answerEndCards(with cards: [EndCard]) { watchPageEndCards = cards }

    func answerChannel(with channel: Channel) { channels[channel.id] = channel }

    func answerNext(with info: NextInfo) { nextInfo = info }

    /// The request recorded as `key` waits for `release(key)`.
    func hold(_ key: String) { heldKeys.insert(key) }

    func release(_ key: String) {
        heldKeys.remove(key)
        held.removeValue(forKey: key)?.resume()
    }

    /// Returns once the request recorded as `key` has arrived.
    func requestArrived(_ key: String) async {
        guard !requests.contains(key) else { return }
        await withCheckedContinuation { arrivalWaiters[key, default: []].append($0) }
    }

    private func record(_ key: String) async {
        requests.append(key)
        for waiter in arrivalWaiters.removeValue(forKey: key) ?? [] { waiter.resume() }
        if heldKeys.contains(key) { await withCheckedContinuation { held[key] = $0 } }
    }

    private func respond(_ client: Client, _ videoId: String) async throws -> PlayerInfo {
        await record("\(client.rawValue) \(videoId)")
        guard let result = answers["\(client.rawValue) \(videoId)"] ?? answers[client.rawValue] else {
            throw APIError.unavailable("no answer from \(client.rawValue)")
        }
        return try result.get()
    }

    // MARK: Playback

    func fetchPlayerInfo(videoId: String, client: PlayerClient) async throws -> PlayerInfo {
        try await respond(Client(client), videoId)
    }
    func fetchSABRInfo(videoId: String, client: PlayerClient) throws -> PlayerInfo {
        sabrRequests.append(client)
        guard let result = sabrAnswers[client] else { throw APIError.missingStreamURLs }
        return try result.get()
    }
    /// The clients asked for a SABR stream; `requests` leaves them out.
    private(set) var sabrRequests: [PlayerClient] = []
    private var sabrAnswers: [PlayerClient: Result<PlayerInfo, any Error>] = [:]
    func answerSABR(_ client: PlayerClient, with result: Result<PlayerInfo, any Error>) { sabrAnswers[client] = result }

    /// The version YouTube's TV page names; without, the page doesn't load.
    func serveTVApp(_ version: String) { tvAppVersion = version }
    private var tvAppVersion: String?
    private(set) var tvAppVersionRequests = 0
    func fetchTVAppVersion() throws -> String {
        tvAppVersionRequests += 1
        guard let tvAppVersion else { throw URLError(.cannotParseResponse) }
        return tvAppVersion
    }

    func fetchNextInfo(videoId: String) async throws -> NextInfo {
        await record("next \(videoId)")
        guard let nextInfo else { throw APIError.unavailable("no /next") }
        return nextInfo
    }
    func search(query: String, continuationToken: String?, filter: SearchFilter) async throws -> VideoGroup {
        await record("search \(query)")
        return VideoGroup(title: query, videos: searchVideos)
    }
    func playsOnlyOverIPv4(_ stream: URL) -> Bool { isOnlyOverIPv4(stream) }
    func fetchEndCards(videoId: String) throws -> [EndCard] { watchPageEndCards }
    func fetchAuthenticatedTrackingURLs(videoId: String) -> PlaybackTrackingURLs? { nil }
    // swiftlint:disable:next function_parameter_count
    func reportPlaybackStarted(
        videoId: String, cpn: String, trackingURLs: PlaybackTrackingURLs?, lengthSeconds: TimeInterval,
        startPosition: TimeInterval, final: Bool
    ) { startedWith.append(trackingURLs) }
    /// The tracking URLs each playback record was opened with.
    private(set) var startedWith: [PlaybackTrackingURLs?] = []
    // swiftlint:disable:next function_parameter_count
    func reportWatchtime(
        videoId: String, cpn: String, trackingURLs: PlaybackTrackingURLs?, lengthSeconds: TimeInterval,
        segmentStart: TimeInterval, segmentEnd: TimeInterval, final: Bool
    ) {}
    private var voteError: (any Error)?
    func failVotes() { voteError = APIError.unavailable("vote") }
    func like(videoId: String) throws { if let voteError { throw voteError } }
    func dislike(videoId: String) throws { if let voteError { throw voteError } }
    func removeLike(videoId: String) throws { if let voteError { throw voteError } }
    func fetchComments(videoId: String) throws -> CommentsPage { throw APIError.unavailable("no comments") }
    func fetchMoreComments(continuation: String) throws -> CommentsPage { throw APIError.unavailable("no comments") }
    func fetchLiveChat(videoId: String) throws -> LiveChatPage? { nil }
    func fetchMoreLiveChat(continuation: String) throws -> LiveChatPage { throw APIError.unavailable("no chat") }

    // MARK: Feeds (unused by the player)

    func setAuthToken(_ token: String?) { authTokens.append(token) }
    private(set) var authTokens: [String?] = []
    func fetchHomeRows(continuationToken: String?) -> [VideoGroup] { [] }
    func fetchSubscriptions(continuationToken: String?) throws -> VideoGroup { throw APIError.unavailable("feed") }
    func fetchHistory(continuationToken: String?) throws -> VideoGroup { throw APIError.unavailable("feed") }
    func fetchLive(region: String) -> [LiveShelf] { [] }
    func fetchShorts() throws -> VideoGroup { throw APIError.unavailable("feed") }
    func fetchUserPlaylists() -> [PlaylistInfo] { [] }
    func addToPlaylist(playlistId: String, videoId: String) {}
    func removeFromPlaylist(playlistId: String, setVideoId: String) {}
    func fetchSubscribedChannels() -> [Channel] { [] }
    func fetchFeedbackPanelTokens(_ panel: FeedbackPanelRef) -> FeedbackPanelTokens { FeedbackPanelTokens() }
    func subscribe(channelId: String) {}
    func unsubscribe(channelId: String) {}
    func fetchChannelThumbnailURL(channelId: String) -> URL? { nil }
    func fetchChannel(channelId: String) throws -> (channel: Channel, videos: VideoGroup) {
        guard let channel = channels[channelId] else { throw APIError.unavailable("feed") }
        return (channel, VideoGroup(title: channel.title, videos: []))
    }
    func fetchChannelVideos(channelId: String, continuationToken: String?) throws -> VideoGroup {
        throw APIError.unavailable("feed")
    }
    func fetchSearchSuggestions(query: String) -> [String] { [] }
    func fetchPlaylistVideos(playlistId: String, continuationToken: String?) throws -> VideoGroup {
        throw APIError.unavailable("feed")
    }
    func addToWatchLater(videoId: String) -> String? { nil }
    func removeFromWatchLater(setVideoId: String) {}
}

/// An empty preload cache that records what the player stores in it.
actor FakePreloadCache: PlaybackPreloadCache {
    private(set) var storedPlayerInfoIds: [String] = []
    private(set) var pausedForNetworkBlock = false
    private var prefetched: [String: CachedVideoData] = [:]

    /// What `consume(videoId:)` hands out for `videoId` (once, as the real cache does).
    func preload(_ data: CachedVideoData, for videoId: String) { prefetched[videoId] = data }

    /// Held at "consume <video id>".
    let gate = Gate()

    func consume(videoId: String) async -> CachedVideoData {
        await gate.pass("consume \(videoId)")
        return prefetched.removeValue(forKey: videoId)
            ?? CachedVideoData(
                playerInfo: nil, trackingURLs: nil, nextInfo: nil, endCards: nil, sponsorSegments: nil,
                deArrowBranding: nil, staleFields: [])
    }
    func inFlightPlayerFetch(videoId: String) -> Task<PlayerInfo?, Never>? { nil }
    func store(playerInfo: PlayerInfo, for videoId: String) { storedPlayerInfoIds.append(videoId) }
    func store(trackingURLs: PlaybackTrackingURLs?, for videoId: String) {}
    func store(nextInfo: NextInfo, for videoId: String) {}
    func store(endCards: [EndCard], for videoId: String) {}
    func store(sponsorSegments: [SponsorSegment]?, for videoId: String) {}
    func invalidatePlayerInfo(for videoId: String) {}
    var isPausedForNetworkBlock: Bool { pausedForNetworkBlock }
    func pauseForNetworkBlock() { pausedForNetworkBlock = true }
    func resumeAfterNetworkBlock() { pausedForNetworkBlock = false }
    func prefetch(
        videoId: String, sponsorCategories: Set<SponsorSegment.Category>, authToken: String?,
        deArrowEnabled: Bool, priority: PrefetchPriority
    ) {}
    func evictAuthSensitiveData() {}
    func evictTrackingURLs() {}
}

// MARK: - Builders

@MainActor
enum PlaybackFixtures {
    /// A player on the fakes, with nothing that writes device state (history, SponsorBlock)
    /// and, by default, no decoder for VP9 or AV1, so none of their paths run.
    /// - Parameter environment: by default the real one, with a stereo output whatever the Simulator's.
    static func player(
        api: FakePlaybackAPI, cache: FakePreloadCache = FakePreloadCache(),
        environment: PlaybackEnvironment = PlaybackEnvironment(
            decoders: VideoDecoders(vp9: { false }, av1: { false }), audioOutput: AudioOutput(channels: { 2 }),
            playerScript: { ScriptedMedia.playerScript })
    ) -> PlaybackViewModel {
        var settings = AppSettings()
        settings.historyState = .disabled
        settings.sponsorBlockEnabled = false
        let player = PlaybackViewModel(
            api: api, preloadCache: cache, settings: settings, environment: environment)
        player.upNextCountdownSeconds = 0
        return player
    }

    static func video(_ id: String) -> Video { Video(id: id, title: "Title \(id)", channelTitle: "Channel") }

    /// A player answer from `client` for `videoId`, with no stream the player can try: the
    /// cascade passes over it, so a test can see which answer the player took.
    static func streamlessInfo(_ videoId: String, from client: String) -> PlayerInfo {
        PlayerInfo(
            video: Video(id: videoId, title: client, channelTitle: "Channel"), formats: [], hlsURL: nil,
            dashURL: nil, captionTracks: [], trackingURLs: nil, endCards: [])
    }

    /// A silent AAC file of `seconds` in a fresh temporary folder: an audio-only stream that
    /// plays without the network.
    static func localAudioFile(seconds: Double) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("audio.m4a")
        let rate = 44_100.0
        let file = try AVAudioFile(
            forWriting: url,
            settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1])
        let frames = AVAudioFrameCount(rate * seconds)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        buffer.frameLength = frames
        try file.write(from: buffer)
        return url
    }
}
