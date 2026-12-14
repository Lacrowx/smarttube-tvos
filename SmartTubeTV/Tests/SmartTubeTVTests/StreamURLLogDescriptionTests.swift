import Foundation
import Testing

@testable import SmartTubeTV

@Suite("Stream URLs in the log")
struct StreamURLLogDescriptionTests {
    @Test("A signed format URL keeps its host, itag and client, never its IP address or signature")
    func queryURL() throws {
        let url = try #require(
            URL(
                string:
                    "https://rr3---sn-abc.googlevideo.com/videoplayback?expire=1&ip=203.0.113.7&itag=137&c=IOS&sig=SECRET"
            ))

        #expect(url.logDescription == "rr3---sn-abc.googlevideo.com/videoplayback itag=137 c=IOS")
    }

    @Test("An HLS manifest URL with its parameters in the path keeps only host, file and itag")
    func pathURL() throws {
        let url = try #require(
            URL(
                string:
                    "https://manifest.googlevideo.com/api/manifest/hls_playlist/expire/1/ip/203.0.113.7/itag/96/sig/SECRET/file/index.m3u8"
            ))

        #expect(url.logDescription == "manifest.googlevideo.com/index.m3u8 itag=96")
    }

    @Test("A player item's error is logged without the failing URL from its user info")
    func errorLeavesOutFailingURL() throws {
        let failing = try #require(URL(string: "https://rr3---sn-abc.googlevideo.com/videoplayback?ip=203.0.113.7"))
        let error = NSError(
            domain: NSURLErrorDomain, code: -1013,
            userInfo: [NSURLErrorFailingURLErrorKey: failing, NSLocalizedDescriptionKey: "refused"])

        #expect(error.logDescription == "\(NSURLErrorDomain) -1013: refused")
    }
}
