import AVFoundation
import Foundation

@testable import SmartTubeCore
@testable import SmartTubeTV

extension PlaybackSession {
    convenience init(of video: Video = PlaybackSession.noVideo, generation: Int = 0) {
        self.init(of: video, generation: generation, api: FakePlaybackAPI(), stage: PlayerStage())
    }

    var loadTask: Task<Void, Never>? { work[.load] }
    var exhaustiveRetryTask: Task<Void, Never>? {
        get { work[.retry] }
        set { work[.retry] = newValue }
    }
    var backgroundUpgradeTask: Task<Void, Never>? {
        get { work[.upgrade] }
        set { work[.upgrade] = newValue }
    }
    var phase2Task: Task<Void, Never>? {
        get { work[.phase2] }
        set { work[.phase2] = newValue }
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

    var webMRemuxServer: WebMRemuxServer? { session.stream?.helper as? WebMRemuxServer }
    var av1PlaylistLoader: InMemoryPlaylistLoader? { session.stream?.helper as? InMemoryPlaylistLoader }

    var playsAfterQualityChange: Bool {
        get { session.playsAfterQualityChange }
        set { session.playsAfterQualityChange = newValue }
    }
    func endPositionHold(_ ticket: Int) { session.endPositionHold(ticket) }

    var itemObserverTask: Task<Void, Never>? {
        get { session.work[.itemOutcome] }
        set { session.work[.itemOutcome] = newValue }
    }
    var durationObserverTask: Task<Void, Never>? {
        get { session.work[.duration] }
        set { session.work[.duration] = newValue }
    }

    func isCurrentLoad(_ load: PlaybackSession) -> Bool { load.isCurrent }

    var qualityManager: PlaybackQualityManager { session.quality }
    func reloadHLSItem(seekTo time: TimeInterval, quality: AppSettings.VideoQuality) {
        reloadHLS(of: session, in: quality, upTo: quality.maxHeight, seekTo: time)
    }
    func reloadHLSItemH264Capped(seekTo time: TimeInterval) {
        reloadHLS(of: session, in: .auto, upTo: 1080, seekTo: time)
    }
    func qualityItemDidBecomeReady(_ item: AVPlayerItem, seekTo time: TimeInterval) {
        qualityItemDidBecomeReady(item, for: session, seekTo: time)
    }
    func qualityItemDidFail(error: Error?, quality: AppSettings.VideoQuality) {
        qualityItemDidFail(of: session, error: error, quality: quality)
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

    func audioOnlyItemFailed(startedAt startTime: TimeInterval, liveToggle: Bool) {
        audioOnlyItemFailed(of: session, startedAt: startTime, liveToggle: liveToggle)
    }
}
