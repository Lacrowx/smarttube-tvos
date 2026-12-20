import AVFoundation
import SmartTubeCore

// MARK: - Audio Track Selection (thin wrapper — logic lives in AudioTrackManager)

extension PlaybackViewModel {

    public func selectAudioTrack(_ track: AudioTrack?) {
        session.audio.selectAudioTrack(track)
    }
}
