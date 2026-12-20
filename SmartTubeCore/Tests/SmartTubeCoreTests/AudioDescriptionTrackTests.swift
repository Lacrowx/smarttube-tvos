import Foundation
import Testing

@testable import SmartTubeCore

/// YouTube marks audio description tracks with the content ID suffix `.2` and the original
/// with `.4`. Audio description must be labelled, never treated as the original and never
/// auto-selected while another track exists.
@Suite("Audio description tracks")
struct AudioDescriptionTrackTests {

    @Test func audioDescriptionIsNeverOriginal() {
        let track = AudioTrack(
            id: "en.2", name: "English", languageCode: "en", isOriginal: true, isAudioDescription: true)
        #expect(track.isOriginal == false)
        #expect(track.withOriginal(true).isOriginal == false)
        #expect(track.withOriginal(true).isAudioDescription == true)
    }

    @Test func autoSelectSkipsAudioDescription() {
        let tracks = [
            AudioTrack(id: "en.2", name: "English AD", languageCode: "en", isOriginal: false, isAudioDescription: true),
            AudioTrack(id: "de", name: "German", languageCode: "de", isOriginal: false),
        ]
        #expect(AudioTrack.autoSelect(from: tracks, preferredLanguage: nil)?.id == "de")
    }

    @Test func autoSelectMatchesTheSameLanguageNotTheSameLetters() {
        let tracks = [("fil", "Filipino"), ("fi-FI", "Finnish")].map {
            AudioTrack(id: $0.0, name: $0.1, languageCode: $0.0, isOriginal: false)
        }
        #expect(AudioTrack.autoSelect(from: tracks, preferredLanguage: "fi")?.id == "fi-FI")
    }

    @Test func autoSelectFallsBackToAudioDescriptionWhenItIsTheOnlyTrack() {
        let tracks = [
            AudioTrack(id: "en.2", name: "English AD", languageCode: "en", isOriginal: false, isAudioDescription: true)
        ]
        #expect(AudioTrack.autoSelect(from: tracks, preferredLanguage: nil)?.id == "en.2")
    }

    @Test func pickerListsAudioDescriptionLast() {
        let tracks = [
            AudioTrack(id: "en.2", name: "English AD", languageCode: "en", isOriginal: false, isAudioDescription: true),
            AudioTrack(id: "fr", name: "French", languageCode: "fr", isOriginal: false),
            AudioTrack(id: "en.4", name: "English", languageCode: "en", isOriginal: true),
        ]
        #expect(tracks.sortedForPicker().map(\.id) == ["en.4", "fr", "en.2"])
    }
}
