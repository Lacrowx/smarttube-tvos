import Foundation
import Testing

@testable import SmartTubeCore

/// Which audio file the AV1, WebM and composition routes play. The audio a TV answer lists for a
/// video with surround sound, as YouTube sent it (2026-12-20).
@Suite("Audio format choice")
struct AudioFormatChoiceTests {
    private func audio(
        _ codecs: String, bitrate: Int, path: String, channels: Int? = nil, isOriginal: Bool? = nil,
        language: String? = nil
    ) -> VideoFormat {
        VideoFormat(
            label: "audio", width: 0, height: 0, fps: 0, mimeType: "audio/mp4; codecs=\"\(codecs)\"",
            url: URL(string: "https://example.com/\(path)"), bitrate: bitrate, isOriginalAudio: isOriginal,
            audioLanguage: language, audioChannels: channels)
    }

    /// The audio files of the TV answer for a video with surround sound.
    private var surroundAnswer: PlayerInfo {
        info([
            audio("iamf.001.001.Opus", bitrate: 396_000, path: "iamf", channels: 6),
            audio("ec-3", bitrate: 384_000, path: "ec-3", channels: 6),
            audio("ac-3", bitrate: 384_000, path: "ac-3", channels: 6),
            audio("mp4a.40.2", bitrate: 130_000, path: "aac", channels: 2),
            audio("mp4a.40.5", bitrate: 50_000, path: "aac-he", channels: 2),
        ])
    }

    private func info(_ formats: [VideoFormat]) -> PlayerInfo {
        PlayerInfo(
            video: Video(id: "v", title: "t", channelTitle: "c"), formats: formats, hlsURL: nil, dashURL: nil,
            captionTracks: [], trackingURLs: nil, endCards: [])
    }

    @Test("Audio the Apple TV can't decode is never chosen, whatever its bitrate")
    func undecodableAudio() {
        let answer = info([
            audio("iamf.001.001.Opus", bitrate: 396_000, path: "iamf"),
            audio("mp4a.40.2", bitrate: 130_000, path: "aac"),
            audio("mp4a.40.5", bitrate: 50_000, path: "aac-he"),
        ])

        #expect(answer.bestAdaptiveAudioURL == URL(string: "https://example.com/aac"))
    }

    @Test("A surround output gets the Dolby Digital Plus file, a stereo one the best stereo file")
    func channelsOfTheOutput() {
        #expect(surroundAnswer.bestAdaptiveAudioFormat(upToChannels: 6)?.url == URL(string: "https://example.com/ec-3"))
        #expect(surroundAnswer.bestAdaptiveAudioFormat(upToChannels: 8)?.url == URL(string: "https://example.com/ec-3"))
        #expect(surroundAnswer.bestAdaptiveAudioFormat(upToChannels: 2)?.url == URL(string: "https://example.com/aac"))
        #expect(surroundAnswer.bestAdaptiveAudioURL == URL(string: "https://example.com/aac"))
    }

    @Test("At the same bitrate, Dolby Digital Plus comes before Dolby Digital")
    func dolbyDigitalPlusBeforeDolbyDigital() {
        let answer = info([
            audio("ac-3", bitrate: 384_000, path: "ac-3", channels: 6),
            audio("ec-3", bitrate: 384_000, path: "ec-3", channels: 6),
            audio("ac-3", bitrate: 384_000, path: "ac-3-again", channels: 6),
        ])

        #expect(answer.bestAdaptiveAudioFormat(upToChannels: 6)?.url == URL(string: "https://example.com/ec-3"))
    }

    @Test(
        "The language picked in Settings comes first, the original where a video doesn't have it",
        arguments: [("de", "de"), ("pt-BR", "pt-BR"), ("ja", "original"), (nil, "original")])
    func preferredLanguage(language: String?, path: String) {
        let answer = info([
            audio("mp4a.40.2", bitrate: 160_000, path: "pt-PT", isOriginal: false, language: "pt-PT"),
            audio("mp4a.40.2", bitrate: 130_000, path: "original", isOriginal: true, language: "en-US"),
            audio("mp4a.40.5", bitrate: 50_000, path: "de-he", isOriginal: false, language: "de-DE"),
            audio("mp4a.40.2", bitrate: 130_000, path: "de", isOriginal: false, language: "de-DE"),
            audio("mp4a.40.2", bitrate: 130_000, path: "pt-BR", isOriginal: false, language: "pt-BR"),
        ])

        #expect(
            answer.bestAdaptiveAudioFormat(upToChannels: 2, preferredLanguage: language)?.url
                == URL(string: "https://example.com/\(path)"))
    }

    @Test("The original language comes before more channels")
    func originalBeforeChannels() {
        let answer = info([
            audio("ec-3", bitrate: 384_000, path: "dub", channels: 6, isOriginal: false),
            audio("mp4a.40.2", bitrate: 130_000, path: "original", channels: 2, isOriginal: true),
        ])

        #expect(answer.bestAdaptiveAudioFormat(upToChannels: 6)?.url == URL(string: "https://example.com/original"))
    }

    @Test("A copy with levelled volume isn't chosen over the track itself, also at a higher bitrate")
    func levelledVolume() async throws {
        let api = answeringAPI(
            ResponseJournal(folder: nil),
            answer: """
                {"playabilityStatus": {"status": "OK"}, "videoDetails": {"title": "A video"},
                 "streamingData": {"adaptiveFormats": [
                   {"itag": 140, "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"", "bitrate": 130990,
                    "url": "https://example.com/track"},
                   {"itag": 140, "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"", "bitrate": 130992,
                    "url": "https://example.com/levelled", "xtags": "CggKA2RyYxIBMQ"}]}}
                """)
        let answer = try await api.fetchPlayerInfo(videoId: "v", client: .androidVR)

        #expect(answer.formats.count == 2)
        #expect(answer.bestAdaptiveAudioURL == URL(string: "https://example.com/track"))
    }

    @Test("With only surround files, a stereo output still gets one, which the player mixes down")
    func onlySurroundFiles() {
        let answer = info([audio("ac-3", bitrate: 384_000, path: "ac-3", channels: 6)])

        #expect(answer.bestAdaptiveAudioFormat(upToChannels: 2)?.url == URL(string: "https://example.com/ac-3"))
    }

    @Test("A recorded answer gives each audio file's channels")
    func recordedChannels() async throws {
        let api = try answeringAPI(ResponseJournal(folder: nil), fixture: "player-androidvr")
        let answer = try await api.fetchPlayerInfo(videoId: "v", client: .androidVR)

        let surround = try #require(answer.bestAdaptiveAudioFormat(upToChannels: 6))
        #expect(surround.audioChannels == 6)
        #expect(surround.bitrate == 389_665)
        let stereo = try #require(answer.bestAdaptiveAudioFormat(upToChannels: 2))
        #expect(stereo.audioChannels == 2)
        #expect(stereo.bitrate == 130_992)
    }
}
