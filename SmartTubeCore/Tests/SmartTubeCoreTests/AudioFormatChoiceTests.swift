import Foundation
import Testing

@testable import SmartTubeCore

/// Which audio file the AV1, WebM and composition routes play. The audio a TV answer lists for a
/// video with surround sound, as YouTube sent it (2026-12-20).
@Suite("Audio format choice")
struct AudioFormatChoiceTests {
    private func audio(_ codecs: String, bitrate: Int, path: String) -> VideoFormat {
        VideoFormat(
            label: "audio", width: 0, height: 0, fps: 0, mimeType: "audio/mp4; codecs=\"\(codecs)\"",
            url: URL(string: "https://example.com/\(path)"), bitrate: bitrate)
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
}
