import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - LoopbackHLSTests
//
// The pure parts of the local servers: HTTP request reading, answers, byte ranges, path routing
// and playlists.

@Suite("Loopback HLS server parts")
struct LoopbackHLSTests {

    // MARK: Request

    @Test func waitsForTheEndOfTheHeader() {
        let partial = Array("GET /v0/3.m4s HTTP/1.1\r\nHost: 127.0.0.1\r\n".utf8)
        #expect(LoopbackHTTPRequest.parse(partial) == .incomplete)
    }

    @Test func readsMethodPathAndRange() {
        let text = "GET /v0/3.m4s HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-99\r\n\r\n"
        #expect(
            LoopbackHTTPRequest.parse(Array(text.utf8))
                == .request(LoopbackHTTPRequest(method: "GET", path: "/v0/3.m4s", range: "bytes=0-99")))
    }

    @Test func rangeHeaderIsCaseInsensitive() {
        let text = "HEAD /audio.m3u8 HTTP/1.1\r\nrange: bytes=-5\r\n\r\n"
        #expect(
            LoopbackHTTPRequest.parse(Array(text.utf8))
                == .request(LoopbackHTTPRequest(method: "HEAD", path: "/audio.m3u8", range: "bytes=-5")))
    }

    @Test func rejectsGarbageAndOversizedHeaders() {
        #expect(LoopbackHTTPRequest.parse(Array("\r\n\r\n".utf8)) == .invalid)
        let huge = [UInt8](repeating: 0x41, count: LoopbackHTTPRequest.maximumHeaderBytes + 1)
        #expect(LoopbackHTTPRequest.parse(huge) == .invalid)
    }

    // MARK: Byte ranges

    @Test func byteRanges() {
        #expect(ByteRange.resolve(nil, length: 100) == .full)
        #expect(ByteRange.resolve("bytes=0-9", length: 100) == .partial(0...9))
        #expect(ByteRange.resolve("bytes=90-200", length: 100) == .partial(90...99))
        #expect(ByteRange.resolve("bytes=40-", length: 100) == .partial(40...99))
        #expect(ByteRange.resolve("bytes=-10", length: 100) == .partial(90...99))
        #expect(ByteRange.resolve("bytes=-500", length: 100) == .partial(0...99))
        #expect(ByteRange.resolve("bytes=100-", length: 100) == .unsatisfiable)
        #expect(ByteRange.resolve("bytes=-0", length: 100) == .unsatisfiable)
        #expect(ByteRange.resolve("bytes=0-", length: 0) == .unsatisfiable)
        #expect(ByteRange.resolve("bytes=9-3", length: 100) == .full)
        #expect(ByteRange.resolve("bytes=0-1,5-6", length: 100) == .full)
        #expect(ByteRange.resolve("items=0-1", length: 100) == .full)
    }

    @Test func responseHeaders() {
        let partial = LoopbackHTTPResponse.header(
            for: .partial(90...99), length: 100, contentType: "video/mp4")
        #expect(partial.hasPrefix("HTTP/1.1 206 Partial Content\r\n"))
        #expect(partial.contains("Content-Length: 10\r\n"))
        #expect(partial.contains("Content-Range: bytes 90-99/100\r\n"))
        #expect(partial.hasSuffix("\r\n\r\n"))
        let refused = LoopbackHTTPResponse.header(for: .unsatisfiable, length: 100, contentType: "video/mp4")
        #expect(refused.hasPrefix("HTTP/1.1 416 Range Not Satisfiable\r\n"))
        #expect(refused.contains("Content-Range: bytes */100\r\n"))
        #expect(refused.contains("Content-Length: 0\r\n"))
        #expect(LoopbackHTTPResponse.header(for: .full, length: 5, contentType: "x").hasPrefix("HTTP/1.1 200 OK\r\n"))
    }

    // MARK: Routes

    @Test func routes() {
        #expect(TrackServerPath("/multivariant.m3u8") == .multivariant)
        #expect(TrackServerPath("/1/media.m3u8") == .playlist(track: 1))
        #expect(TrackServerPath("/0/init.mp4") == .initSegment(track: 0))
        #expect(TrackServerPath("/2/17.m4s") == .segment(track: 2, number: 17))
        #expect(TrackServerPath("/0/x.m4s") == nil)
        #expect(TrackServerPath("/w/1.m4s") == nil)
        #expect(TrackServerPath("/0/1/2.m4s") == nil)
        #expect(TrackServerPath("/../etc/passwd") == nil)
    }

    // MARK: Playlists

    @Test func mediaPlaylistListsEverySegment() {
        #expect(
            TrackServerPlaylists.media(durations: [5, 2.5])
                == "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:5\n#EXT-X-PLAYLIST-TYPE:VOD\n"
                + "#EXT-X-INDEPENDENT-SEGMENTS\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:5.00000,\n0.m4s\n"
                + "#EXTINF:2.50000,\n1.m4s\n#EXT-X-ENDLIST\n")
    }

    @Test func startTagGoesAfterTheVersion() {
        let playlist = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-INDEPENDENT-SEGMENTS\n"
        #expect(
            TrackServerPlaylists.starting(playlist, atSeconds: 61.5)
                == "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-START:TIME-OFFSET=61.500,PRECISE=YES\n#EXT-X-INDEPENDENT-SEGMENTS\n"
        )
        #expect(TrackServerPlaylists.starting(playlist, atSeconds: nil) == playlist)
        #expect(TrackServerPlaylists.starting(playlist, atSeconds: 0) == playlist)
    }

    // MARK: Passing on

    @Test("What a stream server answers is passed on without its other headers")
    func headerPassedOn() throws {
        let url = try #require(URL(string: "https://example.invalid/seg.ts"))
        let response = try #require(
            HTTPURLResponse(
                url: url, statusCode: 206, httpVersion: "HTTP/1.1",
                headerFields: [
                    "Content-Type": "video/mp2t", "Content-Length": "4", "Content-Range": "bytes 0-3/9",
                    "Set-Cookie": "a=b",
                ]))
        #expect(
            LoopbackHTTPResponse.header(passingOn: response)
                == "HTTP/1.1 206 \r\nContent-Type: video/mp2t\r\nContent-Length: 4\r\n"
                + "Content-Range: bytes 0-3/9\r\nConnection: close\r\n\r\n")
    }
}
