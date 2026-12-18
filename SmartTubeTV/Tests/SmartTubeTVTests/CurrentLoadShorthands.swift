import AVFoundation
import Foundation

@testable import SmartTubeCore
@testable import SmartTubeTV

extension PlaybackSession {
    convenience init(of video: Video = PlaybackSession.noVideo, generation: Int = 0) {
        self.init(
            of: video, generation: generation, api: FakePlaybackAPI(), stage: PlayerStage(),
            environment: PlaybackEnvironment())
    }
}

// The load path gets its load passed along. Most tests have one load, the player's: these pass it.
extension PlaybackViewModel {
    @discardableResult
    func didStartPlayback(
        _ item: AVPlayerItem, video: Video, info: PlayerInfo, route: PlaybackRoute
    ) async -> Bool {
        await didStartPlayback(item, for: session, info: info, route: route)
    }

    func loadAsyncPhase2(
        video: Video, cached: CachedVideoData, info: PlayerInfo, tracking: TrackingInputs?, sponsorCached: Bool
    ) async {
        await loadAsyncPhase2(
            for: session, cached: cached, info: info, tracking: tracking, sponsorCached: sponsorCached)
    }

    var webMRemuxServer: WebMRemuxServer? {
        get { session.webMRemuxServer }
        set { session.webMRemuxServer = newValue }
    }
    var av1PlaylistLoader: InMemoryPlaylistLoader? {
        get { session.av1PlaylistLoader }
        set { session.av1PlaylistLoader = newValue }
    }
    func releaseRouteHelpers(notServing item: AVPlayerItem) { session.releaseRouteHelpers(notServing: item) }

    var playsAfterQualityChange: Bool {
        get { session.playsAfterQualityChange }
        set { session.playsAfterQualityChange = newValue }
    }
    func endPositionHold(_ ticket: Int) { session.endPositionHold(ticket) }

    var itemObserverTask: Task<Void, Never>? {
        get { session.itemObserverTask }
        set { session.itemObserverTask = newValue }
    }
    var durationObserverTask: Task<Void, Never>? {
        get { session.durationObserverTask }
        set { session.durationObserverTask = newValue }
    }

    var qualityManager: PlaybackQualityManager { session.quality }
    func reloadHLSItem(seekTo time: TimeInterval, quality: AppSettings.VideoQuality) async {
        await session.quality.reloadHLSItem(seekTo: time, quality: quality)
    }
    func peakBitRate(for height: Int) -> Double { PlaybackQualityManager.peakBitRate(for: height) }

    var likeDislike: LikeDislikeController { session.likeDislike }
    func updateEndScreen(at time: TimeInterval) { session.updateEndScreen(at: time) }

    func exhaustiveRetry(video: Video, originalError: Error?) async {
        await exhaustiveRetry(for: session, originalError: originalError)
    }

    func recoverIfStuckSlow(
        after reading: ThroughputDropDetector.Reading, of item: AVPlayerItem, for video: Video, now: Date
    ) {
        recoverIfStuckSlow(after: reading, of: item, for: session, now: now)
    }

    func loadAudioOnlyItemIfEnabled(seekTo seekTime: TimeInterval = 0, liveToggle: Bool = false) async {
        await loadAudioOnlyItemIfEnabled(for: session, seekTo: seekTime, liveToggle: liveToggle)
    }

    func audioOnlyItemFailed(startedAt startTime: TimeInterval, liveToggle: Bool) async {
        await audioOnlyItemFailed(of: session, startedAt: startTime, liveToggle: liveToggle)
    }
}
