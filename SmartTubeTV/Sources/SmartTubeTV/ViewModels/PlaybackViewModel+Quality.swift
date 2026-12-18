import AVFoundation
import SmartTubeCore
import os

private let qualityLog = AppLogger(category: "Quality")

// MARK: - Stream Format / HLS Quality Selection (thin wrapper — logic lives in PlaybackQualityManager)

extension PlaybackViewModel {

    public func selectFormat(_ format: VideoFormat?) {
        // The switch would replace the item still loading, whose readiness ends the load: the
        // spinner, the resume position and mid-play failure recovery would wait for it forever.
        guard !isLoading else {
            qualityLog.notice("[quality] selectFormat ignored: the video is still loading")
            return
        }
        if let fmt = format {
            qualityLog.notice(
                "[quality] selectFormat → \(fmt.qualityLabel) (\(fmt.codecShortLabel)) \(fmt.width)×\(fmt.height)@\(fmt.fps)fps"
            )
        } else {
            qualityLog.notice("[quality] selectFormat → Auto (clearing selectedFormat)")
        }
        // The tvOS AV1 playlist and the WebM remux item hold every height: cap them in place
        // rather than reload (a reload only accepts MP4 or YouTube's HLS).
        let inPlaceItem = route?.capsQualityInPlace == true ? player.currentItem : nil
        qualityManager.selectFormat(format, inPlace: inPlaceItem)
        // The periodic tick may not fire while the replacement item loads.
        if statsForNerdsVisible { updateStatsSnapshot() }
    }

    var effectiveQuality: AppSettings.VideoQuality {
        qualityManager.effectiveQuality
    }

    func reloadHLSItem(seekTo time: TimeInterval, quality: AppSettings.VideoQuality) async {
        await qualityManager.reloadHLSItem(seekTo: time, quality: quality)
    }

    func fetchHLSVariantURLs(url: URL) async -> [Int: URL] {
        await qualityManager.fetchHLSVariantURLs(url: url)
    }

    func peakBitRate(for height: Int) -> Double {
        qualityManager.peakBitRate(for: height)
    }

}

extension PlaybackViewModel {
    /// Restarts playback once a quality change's item is ready, only if the video was playing
    /// when the change began.
    func resumeAfterQualityChange() {
        guard session.playsAfterQualityChange else { return }
        player.rate = Float(effectivePlaybackSpeed)
        isPlaying = true
    }
}
