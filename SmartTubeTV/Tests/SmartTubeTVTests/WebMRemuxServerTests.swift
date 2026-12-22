import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - WebMRemuxServerTests
//
// What the blocked-network WebM server answers for each path, without a listener or network:
// playlists built once from the index, the init segment, and 404 for anything else.

@Suite("WebM remux server resources")
struct WebMRemuxServerTests {

    private func server(
        video: URL = URL(string: "https://example.invalid/video")!, http: any MediaHTTP = ScriptedMediaHTTP()
    ) -> WebMRemuxServer {
        var index = WebMIndex()
        index.segmentDataStart = 40
        index.durationMs = 9000
        index.width = 3840
        index.height = 2160
        index.frameRate = 30_000 / 1001
        index.cues = [WebMIndex.Cue(timeMs: 0, position: 100), WebMIndex.Cue(timeMs: 5000, position: 1100)]
        let format = VideoFormat(
            label: "2160p", width: 3840, height: 2160, fps: 30, mimeType: "video/webm; codecs=\"vp9\"",
            url: URL(string: "https://example.invalid/video"), bitrate: 16_000)
        let configuration = VP9Configuration(index: index, hdr: false)
        let variant = WebMRemuxServer.Variant(
            format: format, url: video, index: index,
            configuration: configuration, initSegment: [1, 2, 3], segments: index.segments)
        let audioIndex = DASHSegmentIndex(
            initLength: 10, segments: [DASHSegmentIndex.Segment(offset: 10, length: 500, duration: 5)])
        return WebMRemuxServer(
            variants: [variant],
            audio: WebMRemuxServer.Audio(
                url: URL(string: "https://example.invalid/audio")!, index: audioIndex, codec: "mp4a.40.2"),
            userAgent: "test", http: http)
    }

    @Test func servesThePrecomputedPlaylists() async throws {
        let server = server()
        let media = try #require(await server.resource("/v0/video.m3u8"))
        #expect(media.type == "application/vnd.apple.mpegurl")
        #expect(
            String(bytes: media.body, encoding: .utf8)
                == WebMRemuxPlaylists.media(segments: server.variants[0].segments))
        let audio = try #require(await server.resource("/audio.m3u8"))
        #expect(String(bytes: audio.body, encoding: .utf8)?.contains("#EXT-X-BYTERANGE:500@10") == true)
        let multivariant = try #require(await server.resource("/multivariant.m3u8"))
        let text = try #require(String(bytes: multivariant.body, encoding: .utf8))
        #expect(text.contains("v0/video.m3u8"))
        #expect(text.contains("FRAME-RATE=29.970"))
        #expect(!text.contains("EXT-X-START"))
    }

    @Test func servesTheInitSegment() async throws {
        let initSegment = try #require(await server().resource("/v0/init.mp4"))
        #expect(initSegment.body == [1, 2, 3])
        #expect(initSegment.type == "video/mp4")
    }

    @Test(arguments: ["/v1/video.m3u8", "/v1/init.mp4", "/v0/2.m4s", "/nothing", "/v0/video.m3u8/x"])
    func unknownPathsAreNotFound(path: String) async {
        #expect(await server().resource(path) == nil)
    }

    @Test("Downloaded segments count towards the connection's speed, and come from the faster server")
    func measuresDownloads() async throws {
        let id = UUID().uuidString.prefix(8).lowercased()
        let path = "googlevideo.com/videoplayback/mn/sn-\(id)a,sn-\(id)b/mvi/4/fvip/3/video.webm"
        let file = try #require(URL(string: "https://rr4---sn-\(id)a.\(path)"))
        let mirror = try #require(URL(string: "https://rr3---sn-\(id)b.\(path)"))
        let http = ScriptedMediaHTTP()
        http.answer(mirror, status: 206, with: Data(count: 1000))
        StreamHosts.shared.markSlow(try #require(file.host()))
        let server = server(video: file, http: http)

        _ = await server.resource("/v0/0.m4s")

        #expect(http.requests.first?.url == mirror)
        #expect(server.downloads.bytes == 1000)
        #expect(server.downloads.seconds > 0)
    }
}
