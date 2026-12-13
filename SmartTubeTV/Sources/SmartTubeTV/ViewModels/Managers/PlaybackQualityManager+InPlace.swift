import AVFoundation
import SmartTubeCore

private let playerLog = CrashlyticsLogger(category: "Player")

extension PlaybackQualityManager {
    /// Caps an item whose own playlist holds every quality (the AV1 playlist, the WebM remux
    /// item) at `cap` lines, or clears the cap for Auto (`nil`). Only the resolution is capped:
    /// those playlists declare their own peak bitrates, and a fixed bitrate cap could exclude
    /// the very rung picked on a high-bitrate video.
    func applyInPlaceCap(to item: AVPlayerItem, cap: Int?) {
        item.preferredMaximumResolution = cap.map { CGSize(width: CGFloat($0) * 4, height: CGFloat($0)) } ?? .zero
        item.preferredPeakBitRate = 0
        playerLog.notice("Quality → \(cap.map { "\($0)p" } ?? "Auto") in place (resolution cap only)")
    }
}
