import AVFoundation
import MediaPlayer
import SmartTubeCore
import os

// MARK: - Transport Controls & Scrubbing

extension PlaybackViewModel {

    public func togglePlayPause() {
        if videoEnded {
            videoEnded = false
            seek(to: 0)
            player.rate = Float(effectivePlaybackSpeed)
            isPlaying = true
            showControls()
            updateNowPlayingPlayback()
            return
        }
        if isPlaying { player.pause() } else { player.rate = Float(effectivePlaybackSpeed) }
        isPlaying.toggle()
        showControls()
        updateNowPlayingPlayback()
    }

    // MARK: - Scrubbing (slider drag)

    /// Issues a seek to the given time. Does NOT show controls — callers that
    /// want the overlay to appear (user-initiated gestures) must call
    /// `showControls()` themselves after this.
    public func seek(to time: TimeInterval) {
        player.seek(
            to: CMTime(seconds: time, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.currentTime = time }
        }
    }

    public func seekRelative(seconds: TimeInterval) {
        seek(to: max(0, currentTime + seconds))
        showControls()
    }

    public func setPlaybackSpeed(_ speed: Double) {
        // Setting player.rate to a non-zero value on a paused AVPlayer restarts
        // playback — only apply the rate while actively playing.
        if isPlaying {
            player.rate = Float(speed)
        }
    }

}
