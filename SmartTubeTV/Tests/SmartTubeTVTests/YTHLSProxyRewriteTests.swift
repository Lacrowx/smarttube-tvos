import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - YTHLSProxyRewriteTests
//
// The HLS proxy rewrites YouTube's playlists before AVPlayer sees them: variant and audio
// playlist URIs go through the proxy scheme, dubbed variants are filtered, playlists without
// `#EXTINF` get durations from their `/len/` path, and a proof-of-origin token reaches segments.

@Suite("HLS proxy playlist rewriting")
struct YTHLSProxyRewriteTests {

    private let base = URL(string: "https://manifest.googlevideo.com/api/manifest/hls_variant/x")!

    private let multivariant = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="en",URI="https://example.invalid/audio.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=1000,RESOLUTION=1920x1080,AUDIO="a"
        https://example.invalid/1080.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=900,RESOLUTION=1920x1080,AUDIO="a",YT-EXT-AUDIO-CONTENT-ID="de.3"
        https://example.invalid/1080-de.m3u8
        """

    @Test func multivariantURIsGoThroughTheProxyAndDubsAreDropped() {
        let text = YTHLSProxyLoader(ua: "ua").rewritePlaylist(multivariant, baseURL: base)
        #expect(text.contains("URI=\"ytwebhls://example.invalid/audio.m3u8\""))
        #expect(text.contains("\nytwebhls://example.invalid/1080.m3u8"))
        #expect(!text.contains("1080-de.m3u8"))
    }

    @Test func aSelectedDubKeepsOnlyItsVariant() {
        let text = YTHLSProxyLoader(ua: "ua", selectedLanguageContentID: "de.3").rewritePlaylist(
            multivariant, baseURL: base)
        #expect(text.contains("ytwebhls://example.invalid/1080-de.m3u8"))
        #expect(!text.contains("ytwebhls://example.invalid/1080.m3u8\n"))
    }

    @Test func missingDurationsComeFromTheLenPath() {
        let media = "#EXTM3U\nhttps://example.invalid/seg/len/5005/sq/1\nhttps://example.invalid/seg/len/2500/sq/2"
        let text = YTHLSProxyLoader(ua: "ua").rewritePlaylist(media, baseURL: base)
        #expect(text.contains("#EXT-X-TARGETDURATION:6"))
        #expect(text.contains("#EXTINF:5.005000,\nhttps://example.invalid/seg/len/5005/sq/1"))
        #expect(text.contains("#EXTINF:2.500000,\nhttps://example.invalid/seg/len/2500/sq/2"))
        #expect(text.hasSuffix("#EXT-X-ENDLIST"))
    }

    @Test func theTokenIsAppendedToSegmentURLs() {
        let media = "#EXTM3U\n#EXTINF:5.0,\nhttps://example.invalid/seg?a=1\n#EXT-X-ENDLIST"
        let text = YTHLSProxyLoader(ua: "ua", poToken: "tok").rewritePlaylist(media, baseURL: base)
        #expect(text.contains("https://example.invalid/seg?a=1&pot=tok"))
    }
}
