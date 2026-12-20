import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - LoopbackHLSTests
//
// The pure parts of the blocked-network WebM server: HTTP request reading, byte ranges, path
// routing, download partitioning, playlists and the segment waiter bookkeeping.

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
        #expect(WebMRemuxRoute(path: "/multivariant.m3u8") == .multivariant)
        #expect(WebMRemuxRoute(path: "/audio.m3u8") == .audioPlaylist)
        #expect(WebMRemuxRoute(path: "/v1/video.m3u8") == .mediaPlaylist(variant: 1))
        #expect(WebMRemuxRoute(path: "/v0/init.mp4") == .initSegment(variant: 0))
        #expect(WebMRemuxRoute(path: "/v2/17.m4s") == .segment(variant: 2, number: 17))
        #expect(WebMRemuxRoute(path: "/v0/x.m4s") == nil)
        #expect(WebMRemuxRoute(path: "/w0/1.m4s") == nil)
        #expect(WebMRemuxRoute(path: "/v0/1/2.m4s") == nil)
        #expect(WebMRemuxRoute(path: "/../etc/passwd") == nil)
    }

    // MARK: Download parts

    @Test func smallRangesAreOneRequest() {
        #expect(WebMRemuxDownload.parts(start: 100, end: 199, partSize: 1000, maximumParts: 6) == [100...199])
    }

    @Test func aRangeThatEndsBeforeItStartsHasNoParts() {
        #expect(WebMRemuxDownload.parts(start: 100, end: 99, partSize: 1000, maximumParts: 6).isEmpty)
    }

    @Test func largeRangesSplitIntoContiguousParts() {
        let parts = WebMRemuxDownload.parts(start: 10, end: 10 + 9_999, partSize: 1000, maximumParts: 6)
        #expect(parts.count == 6)
        #expect(parts.first?.lowerBound == 10)
        #expect(parts.last?.upperBound == Int64(10_009))
        for (left, right) in zip(parts, parts.dropFirst()) { #expect(left.upperBound + 1 == right.lowerBound) }
        #expect(parts.reduce(0) { $0 + $1.count } == 10_000)
    }

    @Test func partsNeverExceedTheRange() {
        let parts = WebMRemuxDownload.parts(start: 0, end: 2_500, partSize: 1000, maximumParts: 6)
        #expect(parts == [0...833, 834...1667, 1668...2500])
    }

    // MARK: Playlists

    @Test func mediaPlaylistListsEverySegment() {
        let segments = [
            WebMIndex.Segment(start: 100, end: 199, startMs: 0, endMs: 5000),
            WebMIndex.Segment(start: 200, end: nil, startMs: 5000, endMs: 7500),
        ]
        #expect(
            WebMRemuxPlaylists.media(segments: segments)
                == "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:5\n#EXT-X-PLAYLIST-TYPE:VOD\n"
                + "#EXT-X-INDEPENDENT-SEGMENTS\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:5.00000,\n0.m4s\n"
                + "#EXTINF:2.50000,\n1.m4s\n#EXT-X-ENDLIST\n")
    }

    @Test func startTagGoesAfterTheVersion() {
        let playlist = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-INDEPENDENT-SEGMENTS\n"
        #expect(
            WebMRemuxPlaylists.starting(playlist, atSeconds: 61.5)
                == "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-START:TIME-OFFSET=61.500,PRECISE=YES\n#EXT-X-INDEPENDENT-SEGMENTS\n"
        )
        #expect(WebMRemuxPlaylists.starting(playlist, atSeconds: nil) == playlist)
        #expect(WebMRemuxPlaylists.starting(playlist, atSeconds: 0) == playlist)
    }

    // MARK: Waiters

    @Test func theLastLeavingWaiterCancels() {
        var waiters = SegmentWaiters<String>()
        let firstTicket = waiters.join("a")
        let lastTicket = waiters.join("a")
        let first = waiters.leave(firstTicket)
        let last = waiters.leave(lastTicket)
        #expect(!first)
        #expect(last)
    }

    @Test func aWaiterLeavingTwiceDoesNotTakeAnothersPlace() {
        var waiters = SegmentWaiters<String>()
        let cancelled = waiters.join("a")
        let cancelledWasLast = waiters.leave(cancelled)
        let next = waiters.join("a")
        let leftAgain = waiters.leave(cancelled)
        let stillWaited = waiters.unwaited(among: ["a"], keeping: []).isEmpty
        let nextWasLast = waiters.leave(next)
        #expect(cancelledWasLast)
        #expect(!leftAgain)
        #expect(stillWaited)
        #expect(nextWasLast)
    }

    @Test func unwaitedDownloadsAreTheStaleOnes() {
        var waiters = SegmentWaiters<String>()
        _ = waiters.join("v0/5")
        let stale = waiters.unwaited(among: ["v0/5", "v0/6", "v1/9"], keeping: ["v0/6"])
        #expect(stale == ["v1/9"])
    }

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
