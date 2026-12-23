import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - SABRDetectionTests
//
// Regression tests for #204: PlayerInfo.hasOnlyTVClientFiles detects SABR-only
// adaptive streams (c=TVHTML5 URLs) so PlaybackViewModel can skip the 60-second
// AVURLAsset.loadTracks stall and move on to the next fallback client.

@Suite("SABR Detection")
struct SABRDetectionTests {

    // MARK: - Helpers

    private func makeFormat(mimeType: String, urlString: String?) -> VideoFormat {
        VideoFormat(
            label: "test",
            width: 1280, height: 720, fps: 30,
            mimeType: mimeType,
            url: urlString.flatMap { URL(string: $0) }
        )
    }

    private func makePlayerInfo(formats: [VideoFormat]) -> PlayerInfo {
        PlayerInfo(
            video: Video(id: "test", title: "Test", channelTitle: "Channel"),
            formats: formats,
            hlsURL: nil,
            dashURL: nil,
            captionTracks: [],
            trackingURLs: nil,
            endCards: []
        )
    }

    private let sabrURL = "https://rr1.googlevideo.com/videoplayback?itag=137&c=TVHTML5&source=yt"
    private let normalURL = "https://rr1.googlevideo.com/videoplayback?itag=137&c=IOS&source=yt"

    // MARK: - Tests

    @Test func hasOnlyTVClientFiles_allSabrAdaptive_returnsTrue() {
        let formats = [
            makeFormat(mimeType: "video/mp4; codecs=\"avc1.640028\"", urlString: sabrURL),
            makeFormat(mimeType: "video/mp4; codecs=\"avc1.4d401f\"", urlString: sabrURL),
        ]
        let info = makePlayerInfo(formats: formats)
        #expect(info.hasOnlyTVClientFiles == true)
    }

    @Test func hasOnlyTVClientFiles_mixedSabrAndNormal_returnsFalse() {
        let formats = [
            makeFormat(mimeType: "video/mp4; codecs=\"avc1.640028\"", urlString: sabrURL),
            makeFormat(mimeType: "video/mp4; codecs=\"avc1.4d401f\"", urlString: normalURL),
        ]
        let info = makePlayerInfo(formats: formats)
        #expect(info.hasOnlyTVClientFiles == false)
    }

    @Test func hasOnlyTVClientFiles_noAdaptiveFormats_returnsFalse() {
        let info = makePlayerInfo(formats: [])
        #expect(info.hasOnlyTVClientFiles == false)
    }

    @Test func hasOnlyTVClientFiles_muxedFormatOnly_returnsFalse() {
        // Muxed formats have ", " in mimeType — excluded from adaptive check
        let formats = [
            makeFormat(mimeType: "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"", urlString: sabrURL)
        ]
        let info = makePlayerInfo(formats: formats)
        #expect(info.hasOnlyTVClientFiles == false)
    }

    @Test func hasOnlyTVClientFiles_normalAdaptiveURL_returnsFalse() {
        let formats = [
            makeFormat(mimeType: "video/mp4; codecs=\"avc1.640028\"", urlString: normalURL)
        ]
        let info = makePlayerInfo(formats: formats)
        #expect(info.hasOnlyTVClientFiles == false)
    }

    @Test func hasOnlyTVClientFiles_nilURL_returnsFalse() {
        let formats = [
            makeFormat(mimeType: "video/mp4; codecs=\"avc1.640028\"", urlString: nil)
        ]
        let info = makePlayerInfo(formats: formats)
        #expect(info.hasOnlyTVClientFiles == false)
    }
}
