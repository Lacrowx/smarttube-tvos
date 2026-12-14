import Foundation
import SmartTubeCore

// MARK: - Caption Track Selection (thin wrapper — logic lives in CaptionsManager)

extension PlaybackViewModel {

    public func selectCaption(_ track: CaptionTrack?) {
        captionsManager.selectCaption(track, currentTime: currentTime)
        settings.preferredCaptionLanguage = track?.languageCode
        persistCaptionLanguage?(track?.languageCode)
    }

    func updateCaptionCue(for time: TimeInterval) {
        captionsManager.updateCaptionCue(for: time)
    }

    /// Nil preference leaves captions off.
    func autoApplyCaptionPreference(tracks: [CaptionTrack]) {
        guard let code = settings.preferredCaptionLanguage, !code.isEmpty, !tracks.isEmpty else {
            return
        }
        if let match = tracks.preferredMatch(for: code) {
            captionsManager.selectCaption(match, currentTime: currentTime)
        }
        // No match: leave captions off rather than forcing a wrong language.
    }
}
