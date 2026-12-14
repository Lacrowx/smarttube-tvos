import SmartTubeCore

/// What the player uses of `VideoPreloadCache`: the prefetched data for the video it loads, the
/// stores after its own requests, and the prefetch of what plays next. A protocol so tests can
/// load videos against a fake.
public protocol PlaybackPreloadCache: AnyObject, Sendable {
    func consume(videoId: String) async -> CachedVideoData
    func inFlightPlayerFetch(videoId: String) async -> Task<PlayerInfo?, Never>?
    func store(playerInfo: PlayerInfo, for videoId: String) async
    func store(trackingURLs: PlaybackTrackingURLs?, for videoId: String) async
    func store(nextInfo: NextInfo, for videoId: String) async
    func store(endCards: [EndCard], for videoId: String) async
    func store(sponsorSegments: [SponsorSegment]?, for videoId: String) async
    func invalidatePlayerInfo(for videoId: String) async
    var isPausedForNetworkBlock: Bool { get async }
    func pauseForNetworkBlock() async
    func prefetch(
        videoId: String, sponsorCategories: Set<SponsorSegment.Category>, authToken: String?,
        deArrowEnabled: Bool, priority: PrefetchPriority) async
    func setAuthToken(_ token: String?) async
    func evictAuthSensitiveData() async
    func evictTrackingURLs() async
}

extension VideoPreloadCache: PlaybackPreloadCache {}
