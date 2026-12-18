import AVFoundation
import Foundation

@testable import SmartTubeCore
@testable import SmartTubeTV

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
