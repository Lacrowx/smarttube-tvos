import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - HLSAudioRenditionTests
//
// Audio-only mode plays one audio rendition of the HLS master: the one in the language being
// heard, at the quality the best video variant would pair with it.

@Suite("HLS audio rendition")
struct HLSAudioRenditionTests {

    private let multivariant = """
        #EXTM3U
        #EXT-X-MEDIA:URI="https://example.invalid/233/de.m3u8",TYPE=AUDIO,GROUP-ID="233",LANGUAGE="de-DE",NAME="Deutsch - dubbed-auto",DEFAULT=NO
        #EXT-X-MEDIA:URI="https://example.invalid/233/en.m3u8",TYPE=AUDIO,GROUP-ID="233",LANGUAGE="en-US",NAME="American English - original",DEFAULT=YES
        #EXT-X-MEDIA:URI="https://example.invalid/234/de.m3u8",TYPE=AUDIO,GROUP-ID="234",LANGUAGE="de-DE",NAME="Deutsch - dubbed-auto",DEFAULT=NO
        #EXT-X-MEDIA:URI="https://example.invalid/234/en-ad.m3u8",TYPE=AUDIO,GROUP-ID="234",LANGUAGE="en-US",NAME="American English - descriptive",DEFAULT=NO
        #EXT-X-MEDIA:URI="https://example.invalid/234/en.m3u8",TYPE=AUDIO,GROUP-ID="234",LANGUAGE="en-US",NAME="American English - original",DEFAULT=YES
        #EXT-X-STREAM-INF:BANDWIDTH=300000,CODECS="avc1.4d400c,mp4a.40.5",RESOLUTION=256x144,AUDIO="233"
        https://example.invalid/144.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=4500000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1920x1080,AUDIO="234"
        https://example.invalid/1080.m3u8
        """

    private func track(_ language: String, audioDescription: Bool = false) -> AudioTrack {
        AudioTrack(
            id: language, name: language, languageCode: language, isOriginal: false,
            isAudioDescription: audioDescription)
    }

    @Test func playsTheOriginalOfTheBestVariantsGroupWhenNoTrackIsChosen() {
        #expect(
            hlsAudioRenditionURL(in: multivariant, for: nil)?.absoluteString == "https://example.invalid/234/en.m3u8")
    }

    @Test func playsTheLanguageBeingHeard() {
        #expect(
            hlsAudioRenditionURL(in: multivariant, for: track("de-DE"))?.absoluteString
                == "https://example.invalid/234/de.m3u8")
    }

    @Test func keepsAnAudioDescriptionApartFromTheOriginal() {
        #expect(
            hlsAudioRenditionURL(in: multivariant, for: track("en-US"))?.absoluteString
                == "https://example.invalid/234/en.m3u8")
        #expect(
            hlsAudioRenditionURL(in: multivariant, for: track("en-US", audioDescription: true))?.absoluteString
                == "https://example.invalid/234/en-ad.m3u8")
    }

    @Test func fallsBackToTheOriginalForALanguageTheGroupLacks() {
        #expect(
            hlsAudioRenditionURL(in: multivariant, for: track("fr-FR"))?.absoluteString
                == "https://example.invalid/234/en.m3u8")
    }

    @Test func hasNoAnswerWithoutAudioRenditions() {
        let videoOnly = multivariant.components(separatedBy: "\n").filter { !$0.hasPrefix("#EXT-X-MEDIA:") }
            .joined(separator: "\n")
        #expect(hlsAudioRenditionURL(in: videoOnly, for: nil) == nil)
    }
}
