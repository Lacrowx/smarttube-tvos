import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - YTHLSProxyRewriteTests
//
// The HLS proxy rewrites YouTube's playlists before AVPlayer sees them: variant and audio
// playlist URIs go through the proxy scheme, dubbed variants are dropped, and playlists without
// `#EXTINF` get durations from their `/len/` path.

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

    @Test func missingDurationsComeFromTheLenPath() {
        let media = "#EXTM3U\nhttps://example.invalid/seg/len/5005/sq/1\nhttps://example.invalid/seg/len/2500/sq/2"
        let text = YTHLSProxyLoader(ua: "ua").rewritePlaylist(media, baseURL: base)
        #expect(text.contains("#EXT-X-TARGETDURATION:6"))
        #expect(text.contains("#EXTINF:5.005000,\nhttps://example.invalid/seg/len/5005/sq/1"))
        #expect(text.contains("#EXTINF:2.500000,\nhttps://example.invalid/seg/len/2500/sq/2"))
        #expect(text.hasSuffix("#EXT-X-ENDLIST"))
    }

    @Test func missingDurationsWithWindowsLineEndingsStillGetATargetDuration() {
        let media = "#EXTM3U\r\nhttps://example.invalid/seg/len/5005/sq/1\r\n"
        let text = YTHLSProxyLoader(ua: "ua").rewritePlaylist(media, baseURL: base)
        #expect(text.contains("#EXT-X-TARGETDURATION:6"))
    }

    @Test func roundedFrameRatesBecomeTheExactOne() {
        let rounded = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=2000,FRAME-RATE=24,RESOLUTION=1920x1080
            https://example.invalid/1080.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=100,RESOLUTION=256x144,FRAME-RATE=12
            https://example.invalid/144.m3u8
            """
        let text = YTHLSProxyLoader(ua: "ua", exactFrameRate: 24_000 / 1001).rewritePlaylist(rounded, baseURL: base)
        #expect(text.contains("BANDWIDTH=2000,FRAME-RATE=23.976,RESOLUTION=1920x1080"))
        #expect(text.contains("RESOLUTION=256x144,FRAME-RATE=12\n"))
    }
}
