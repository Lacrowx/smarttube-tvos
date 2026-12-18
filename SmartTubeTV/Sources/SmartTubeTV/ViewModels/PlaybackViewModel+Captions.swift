import Foundation
import SmartTubeCore

// MARK: - Caption Track Selection (thin wrapper — logic lives in CaptionsManager)

extension PlaybackViewModel {

    public func selectCaption(_ track: CaptionTrack?) {
        session.captions.selectCaption(track, currentTime: currentTime)
        settings.preferredCaptionLanguage = track?.languageCode
        persistCaptionLanguage?(track?.languageCode)
    }

    func updateCaptionCue(for time: TimeInterval) {
        session.captions.updateCaptionCue(for: time)
    }

    /// Nil preference leaves captions off.
    func autoApplyCaptionPreference(tracks: [CaptionTrack], to load: PlaybackSession) {
        guard let code = settings.preferredCaptionLanguage, !code.isEmpty, !tracks.isEmpty else {
            return
        }
        if let match = tracks.preferredMatch(for: code) {
            load.captions.selectCaption(match, currentTime: load.currentTime)
        }
        // No match: leave captions off rather than forcing a wrong language.
    }
}
