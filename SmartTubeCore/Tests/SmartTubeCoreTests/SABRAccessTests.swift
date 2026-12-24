import Foundation
import Testing

@testable import SmartTubeCore

// Which server a SABR stream is asked for on.

private let (first, second) = ("rr4---sn-aaaa.googlevideo.com", "rr3---sn-bbbb.googlevideo.com")

private func address(on host: String = first, servers: String = "sn-aaaa,sn-bbbb", _ rest: String = "") -> URL {
    // swiftlint:disable:next force_unwrapping
    URL(string: "https://\(host)/videoplayback?mn=\(servers)&mvi=4&fvip=3\(rest)")!
}

private func stream(at url: URL = address(), itags: [Int] = [137, 140], configuration: String = "old") -> SABRStream {
    SABRStream(
        url: url,
        formats: itags.map {
            SABRStream.Format(
                id: SABRStream.FormatID(itag: $0, lastModified: 1, tags: nil),
                description: VideoFormat(label: "", width: 0, height: 0, fps: 30, mimeType: "video/mp4"))
        }, client: .iOSGoogleApp, configuration: Data(configuration.utf8))
}

@Suite("Servers of a SABR stream")
struct SABRServerChoiceTests {
    private let redirect = address(on: "rr4---sn-cccc.googlevideo.com", servers: "sn-cccc,sn-dddd")

    @Test("A stream leaves a server that failed for its other one, all copies of it at once")
    func leaves() {
        let stream = stream()
        let copy = stream
        #expect(stream.hasOtherServer)
        #expect(stream.leave(first))
        #expect(copy.url == address(on: second))
        #expect(!stream.hasOtherServer)
    }

    @Test("Requests that fail together leave a server once")
    func leavesOnce() {
        let stream = stream()
        #expect(stream.leave(first))
        #expect(stream.leave(first))
        #expect(stream.url == address(on: second))
    }

    @Test("Without a server left it stays where it is")
    func noneLeft() {
        let stream = stream()
        #expect(stream.leave(first))
        #expect(!stream.leave(second))
        #expect(stream.url == address(on: second))
        #expect(!SmartTubeCoreTests.stream(at: address(servers: "sn-aaaa")).hasOtherServer)
    }

    @Test("From a redirect that failed it goes to that one's other server, then back to its own two")
    func redirected() {
        let stream = stream()
        #expect(!stream.isRedirected)
        #expect(stream.follow(redirect))
        #expect(stream.isRedirected)
        #expect(stream.leave("rr4---sn-cccc.googlevideo.com"))
        #expect(stream.url.host() == "rr3---sn-dddd.googlevideo.com")
        #expect(stream.leave("rr3---sn-dddd.googlevideo.com"))
        #expect(stream.url == address())
        #expect(!stream.isRedirected)
        #expect(!stream.follow(redirect), "it has failed before")
        #expect(stream.leave(first))
        #expect(stream.url == address(on: second))
        #expect(!stream.leave(second))
    }

    @Test("A stream that starts again where it was redirected to still knows its own servers")
    func startsAgain() {
        let stream = stream()
        #expect(stream.follow(redirect))
        stream.move(to: stream.url)
        #expect(stream.isRedirected)
    }

    @Test("A corrected address is the one it comes back to")
    func corrected() {
        let stream = stream()
        stream.correctAddress(to: address("&n=solved"))
        #expect(stream.follow(redirect))
        #expect(stream.leave("rr4---sn-cccc.googlevideo.com"))
        #expect(stream.leave("rr3---sn-dddd.googlevideo.com"))
        #expect(stream.url == address("&n=solved"))
    }
}
