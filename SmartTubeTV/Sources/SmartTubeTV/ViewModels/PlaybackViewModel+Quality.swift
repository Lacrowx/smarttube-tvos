import AVFoundation
import SmartTubeCore
import os

private let qualityLog = CrashlyticsLogger(category: "Quality")

// MARK: - Stream Format / HLS Quality Selection (thin wrapper — logic lives in PlaybackQualityManager)

extension PlaybackViewModel {

    public func selectFormat(_ format: VideoFormat?) {
        if let fmt = format {
            qualityLog.notice(
                "[quality] selectFormat → \(fmt.qualityLabel) (\(fmt.codecShortLabel)) \(fmt.width)×\(fmt.height)@\(fmt.fps)fps"
            )
        } else {
            qualityLog.notice("[quality] selectFormat → Auto (clearing selectedFormat)")
        }
        // The tvOS AV1 playlist and the WebM remux item hold every height: cap them in place
        // rather than reload (a reload only accepts MP4 or YouTube's HLS).
        let inPlaceItem = av1PlaylistLoader != nil || webMRemuxServer != nil ? player.currentItem : nil
        qualityManager.selectFormat(format, inPlace: inPlaceItem)
        // Refresh Stats for Nerds immediately so the overlay shows the new quality
        // without waiting for the next periodic-observer tick (which may not fire
        // while the player is loading the replacement item).
        if statsForNerdsVisible { updateStatsSnapshot() }
    }

    /// Quality cap for recovery/stream-selection paths: the per-video pick when
    /// one exists, otherwise the persisted default (`settings.preferredQuality`).
    var effectiveQuality: AppSettings.VideoQuality {
        qualityManager.effectiveQuality
    }

    func reloadHLSItem(seekTo time: TimeInterval, quality: AppSettings.VideoQuality) async {
        await qualityManager.reloadHLSItem(seekTo: time, quality: quality)
    }

    func fetchHLSVariantURLs(url: URL) async -> [Int: URL] {
        await qualityManager.fetchHLSVariantURLs(url: url)
    }

    static func deduplicatedVideoFormats(_ formats: [VideoFormat]) -> [VideoFormat] {
        PlaybackQualityManager.deduplicatedVideoFormats(formats)
    }

    func peakBitRate(for height: Int) -> Double {
        qualityManager.peakBitRate(for: height)
    }

}

extension PlaybackViewModel {
    /// Restarts playback once a quality change's item is ready, only if the video was playing
    /// when the change began.
    func resumeAfterQualityChange() {
        guard playsAfterQualityChange else { return }
        player.rate = Float(effectivePlaybackSpeed)
        isPlaying = true
    }
}
