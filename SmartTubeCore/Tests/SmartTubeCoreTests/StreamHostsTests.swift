import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Stream hosts")
struct StreamHostsTests {
    private let hls =
        "https://rr4---sn-aaaa.googlevideo.com/videoplayback/id/x/itag/229/mn/sn-aaaa,sn-bbbb/mvi/4/fvip/3/file/seg.ts"
    private let hlsMirror =
        "https://rr3---sn-bbbb.googlevideo.com/videoplayback/id/x/itag/229/mn/sn-aaaa,sn-bbbb/mvi/4/fvip/3/file/seg.ts"
    private let dash =
        "https://rr4---sn-aaaa.googlevideo.com/videoplayback?itag=401&mn=sn-aaaa%2Csn-bbbb&mvi=4&fvip=3&sig=A%3D"

    @Test("The mirror is the URL's other server, for path and query URLs")
    func mirror() throws {
        #expect(StreamHosts.mirror(of: try #require(URL(string: hls)))?.absoluteString == hlsMirror)
        #expect(
            StreamHosts.mirror(of: try #require(URL(string: dash)))?.absoluteString
                == dash.replacingOccurrences(of: "rr4---sn-aaaa", with: "rr3---sn-bbbb"))
    }

    @Test("The mirror's mirror is the first server again")
    func mirrorBack() throws {
        #expect(StreamHosts.mirror(of: try #require(URL(string: hlsMirror)))?.absoluteString == hls)
    }

    @Test("No mirror when the URL names one server or isn't a stream")
    func noMirror() throws {
        for string in [
            "https://rr4---sn-aaaa.googlevideo.com/videoplayback?mn=sn-aaaa&mvi=4&fvip=3",
            "https://i.ytimg.com/vi/x/hq720.jpg",
        ] {
            #expect(StreamHosts.mirror(of: try #require(URL(string: string))) == nil)
        }
    }

    @Test("A URL issued to an IPv4 address, in its path or query")
    func issuedToIPv4() throws {
        for (string, expected) in [
            ("https://rr4---sn-aaaa.googlevideo.com/videoplayback/ip/203.0.113.7/id/x/file/seg.ts", true),
            ("https://rr4---sn-aaaa.googlevideo.com/videoplayback?itag=401&ip=203.0.113.7", true),
            ("https://rr4---sn-aaaa.googlevideo.com/videoplayback/ip/2001:db8::7/id/x/file/seg.ts", false),
            ("https://rr4---sn-aaaa.googlevideo.com/videoplayback?itag=401&ip=2001%3Adb8%3A%3A7", false),
            (hls, false),
        ] {
            #expect(StreamHosts.isIssuedToIPv4(try #require(URL(string: string))) == expected, "\(string)")
        }
    }

    @Test("Only URLs on a slow host move to their mirror")
    func reroute() throws {
        let hosts = StreamHosts()
        let url = try #require(URL(string: hls))
        #expect(hosts.reroute(url) == url)
        hosts.markSlow("rr4---sn-aaaa.googlevideo.com")
        #expect(hosts.reroute(url).absoluteString == hlsMirror)
        hosts.markSlow("rr3---sn-bbbb.googlevideo.com")
        #expect(hosts.reroute(url) == url, "both slow: nothing better to move to")
    }

    @Test("A playlist's segments move together; other lines stay")
    func reroutePlaylist() {
        let hosts = StreamHosts()
        let playlist = "#EXTM3U\n#EXTINF:5.24,\n\(hls)\n#EXTINF:5.16,\n\(hls)\n#EXT-X-ENDLIST\n"
        #expect(hosts.reroute(playlist: playlist) == playlist)
        hosts.markSlow("rr4---sn-aaaa.googlevideo.com")
        #expect(hosts.reroute(playlist: playlist) == playlist.replacingOccurrences(of: hls, with: hlsMirror))
    }

    @Test("A slow host is forgotten after half an hour")
    func expires() throws {
        let hosts = StreamHosts()
        let url = try #require(URL(string: hls))
        let start = Date(timeIntervalSinceReferenceDate: 0)
        hosts.markSlow("rr4---sn-aaaa.googlevideo.com", now: start)
        #expect(hosts.reroute(url, now: start.addingTimeInterval(29 * 60)) != url)
        #expect(hosts.reroute(url, now: start.addingTimeInterval(31 * 60)) == url)
    }
}
