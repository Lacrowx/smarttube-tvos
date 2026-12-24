import Foundation
import Testing

@testable import SmartTubeCore

// Which server a SABR stream is asked for on, and how it goes on once its player answer has expired.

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

@Suite("Renewing a SABR stream")
struct SABRRenewalTests {
    private actor Answers {
        private var answers: [Result<SABRStream, any Error>]
        private(set) var requests = 0

        init(_ answers: [Result<SABRStream, any Error>]) { self.answers = answers }

        func next() throws -> SABRStream? {
            requests += 1
            return answers.isEmpty ? nil : try answers.removeFirst().get()
        }
    }

    /// 2001, 2286, and a time between them.
    private static let (past, future) = ("&expire=1000000000", "&expire=9999999999")
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func renewing(
        _ stream: SABRStream, with answers: Result<SABRStream, any Error>...
    ) -> Answers {
        let answers = Answers(answers)
        stream.renews { try await answers.next() }
        return answers
    }

    @Test("An expired stream goes on with the next player answer")
    func expired() async throws {
        let stream = stream(at: address(Self.past))
        let answers = renewing(
            stream, with: .success(SmartTubeCoreTests.stream(at: address(Self.future), configuration: "new")))
        #expect(stream.hasExpired)
        #expect(stream.configuration == Data("old".utf8))
        await stream.renewIfExpiring()
        #expect(!stream.hasExpired)
        #expect(stream.url == address(Self.future))
        #expect(stream.configuration == Data("new".utf8))
        await stream.renewIfExpiring()
        #expect(await answers.requests == 1)
    }

    @Test("One that is still served a while, or doesn't say how long, isn't renewed", arguments: [future, ""])
    func notExpired(expiry: String) async {
        let stream = stream(at: address(expiry))
        let answers = renewing(stream)
        await stream.renewIfExpiring()
        #expect(await answers.requests == 0)
    }

    @Test("One that expires in a moment is asked for meanwhile, but not waited for")
    func expiresSoon() async {
        let stream = stream(at: address("&expire=2000000060"))
        let (arrivals, arrival) = AsyncStream.makeStream(of: Void.self)
        stream.renews {
            arrival.yield()
            for await _ in AsyncStream<Void>.makeStream().stream {}
            return nil
        }
        await stream.access.renewIfExpiring(stream, now: Self.now)
        for await _ in arrivals { break }
        #expect(stream.url == address("&expire=2000000060"))
    }

    @Test("A request for the next answer that failed isn't repeated for every segment")
    func fails() async {
        let stream = stream(at: address(Self.past))
        let answers = renewing(stream, with: .failure(URLError(.notConnectedToInternet)))
        for _ in 0..<3 { await stream.renewIfExpiring() }
        #expect(await answers.requests == 1)
        #expect(stream.hasExpired)
    }

    @Test(
        "An answer without the files in use, or one issued to IPv4 instead of IPv6, isn't taken",
        arguments: [true, false])
    func otherFiles(lacksFile: Bool) async {
        let stream = stream(at: address(Self.past + "&ip=2001%3Adb8%3A%3A7"))
        let ip = lacksFile ? "&ip=2001%3Adb8%3A%3A8" : "&ip=203.0.113.7"
        let new = SmartTubeCoreTests.stream(at: address(Self.future + ip), itags: lacksFile ? [137] : [137, 140])
        _ = renewing(stream, with: .success(new))
        await stream.renewIfExpiring()
        #expect(stream.hasExpired)
    }

    @Test("One issued to IPv6 instead of IPv4 is")
    func fromIPv4ToIPv6() async {
        let stream = stream(at: address(Self.past + "&ip=203.0.113.7"))
        let new = SmartTubeCoreTests.stream(at: address(Self.future + "&ip=2001%3Adb8%3A%3A7"))
        _ = renewing(stream, with: .success(new))
        await stream.renewIfExpiring()
        #expect(stream.url == new.url)
    }

    @Test("Requests YouTube refused together for want of a new answer share one; a later refusal gets none")
    func refused() async throws {
        let stream = stream(at: address(Self.future))
        let new = SmartTubeCoreTests.stream(at: address(on: second, Self.future), configuration: "new")
        let answers = renewing(stream, with: .success(new), .success(new))
        let grant = stream.grant
        async let one = stream.renew(after: grant)
        async let other = stream.renew(after: grant)
        #expect(await [one, other] == [true, true])
        #expect(stream.configuration == Data("new".utf8))
        #expect(await !stream.renew(after: stream.grant))
        #expect(await answers.requests == 1)
    }

    @Test("A stream knows how to ask for its next answer")
    func fromTheAPI() async throws {
        let answer = #"""
            {"playabilityStatus": {"status": "OK"},
             "streamingData": {"serverAbrStreamingUrl": "https://example.com/abr?expire=1000000000", "adaptiveFormats": [
               {"itag": 137, "lastModified": "1", "mimeType": "video/mp4; codecs=\"avc1.640028\"", "height": 1080}]},
             "playerConfig": {"mediaCommonConfig": {"mediaUstreamerRequestConfig": {"videoPlaybackUstreamerConfig": "AA"}}}}
            """#
        let api = answeringAPI(ResponseJournal(folder: nil), answer: answer)
        let stream = try #require(try await api.fetchSABRInfo(videoId: "v", client: .iOSGoogleApp).sabr)
        #expect(await stream.renew(after: stream.grant))
    }
}
