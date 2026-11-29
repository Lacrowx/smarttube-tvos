import Foundation
import Testing

@testable import SmartTubeIOSCore

/// YouTube marks audio description tracks with the content ID suffix `.2` and the original
/// with `.4`. Audio description must be labelled, never treated as the original and never
/// auto-selected while another track exists.
@Suite("Audio description tracks")
struct AudioDescriptionTrackTests {

    @Test func contentKindFromSuffix() {
        #expect(YouTubeAudioContentKind(contentID: "en.4") == .original)
        #expect(YouTubeAudioContentKind(contentID: "en-US.2") == .audioDescription)
        #expect(YouTubeAudioContentKind(contentID: "de-DE.10") == .other)
        #expect(YouTubeAudioContentKind(contentID: "en") == .other)
    }

    @Test func parserLabelsAudioDescriptionTrack() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720
            https://example.com/original.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID="en.2"
            https://example.com/en-ad.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID="ja-JP.1"
            https://example.com/ja.m3u8
            """
        let tracks = parseHLSAudioLanguages(from: manifest)
        let audioDescription = tracks.first { $0.contentID == "en.2" }
        #expect(audioDescription?.isAudioDescription == true)
        #expect(audioDescription?.isOriginal == false)
        #expect(audioDescription?.name.hasSuffix("(audio description)") == true)
        #expect(tracks.first { $0.contentID == "ja-JP.1" }?.isAudioDescription == false)
    }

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
