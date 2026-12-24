import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// A SABR stream whose server fails goes on from another one, and one that has expired with the next player answer.

@Suite("SABR stream that fails on the way", .timeLimit(.minutes(1)))
struct SABRFailoverTests {
    private let media = Data(0..<100)
    private let format = SABRStream.format(1, height: 1080, "video/mp4; codecs=\"avc1.640028\"")
    /// Servers of its own for each test, as `StreamHosts.shared` is the whole app's.
    private let name = UUID().uuidString.prefix(8).lowercased()
    private var first: String { "rr4---sn-\(name)a.googlevideo.com" }
    private var second: String { "rr3---sn-\(name)b.googlevideo.com" }
    private let elsewhere = "rr1---sn-redirect.googlevideo.com"

    private func address(on host: String) throws -> URL {
        try #require(URL(string: "https://\(host)/videoplayback?mn=sn-\(name)a,sn-\(name)b&mvi=4&fvip=3"))
    }

    private func file(_ http: SABRServer) throws -> SABRFile {
        SABRFile(
            stream: .scripted([format], at: try address(on: first)), format: format, http: http, overIPv4: false)
    }

    private func segment(
        of file: SABRFile, _ piece: SABRStream.Piece = .segment(.init(number: 1, startMs: 0, durationMs: 5000))
    ) async throws -> Data {
        var bytes = Data()
        try await file.deliver(piece) { bytes += $0 }
        return bytes
    }

    private func hosts(asked http: SABRServer) -> [String?] { http.requests.map { $0.request.url?.host() } }

    @Test(
        "A server that is silent or can't be reached is left for the other one, for good",
        arguments: [URLError.Code.timedOut, .networkConnectionLost])
    func unreachable(failure: URLError.Code) async throws {
        let http = SABRServer([.media(media), .media(media)])
        http.fail(first, with: failure)
        let file = try file(http)
        for _ in 0..<2 { #expect(try await segment(of: file) == media) }
        #expect(hosts(asked: http) == [first, second, second])
        // The first one has to answer before AVPlayer gives up; the last one may take its time.
        #expect(http.requests.map(\.request.timeoutInterval) == [3, 10, 10])
        #expect(StreamHosts.shared.reroute(try address(on: first)) == (try address(on: second)))
    }

    @Test("So is one with an error of its own, but not one that refuses the stream")
    func serverError() async throws {
        let http = SABRServer([.refused(status: 503), .media(media)])
        #expect(try await segment(of: file(http)) == media)
        #expect(hosts(asked: http) == [first, second])

        let refusing = SABRServer([.refused(status: 410)])
        await #expect(throws: StreamFile.HTTPRefusal.self) { try await segment(of: file(refusing)) }
        #expect(hosts(asked: refusing) == [first])
    }

    @Test("With both servers silent each is asked once")
    func bothSilent() async throws {
        let http = SABRServer()
        for host in [first, second] { http.fail(host, with: .timedOut) }
        await #expect(throws: URLError(.timedOut)) { try await segment(of: file(http)) }
        #expect(hosts(asked: http) == [first, second])
    }

    @Test("A connection lost midway is no reason to leave the server")
    func cutShort() async throws {
        let http = SABRServer([.media(media, sent: 35, losesConnection: true), .media(media)])
        #expect(try await segment(of: file(http)) == media)
        #expect(hosts(asked: http) == [first, first])
    }

    @Test("A live segment is waited for: YouTube holds it until it is there")
    func liveSegment() async throws {
        let http = SABRServer([.media(media)])
        #expect(try await segment(of: file(http), .moment(ms: 1000)) == media)
        #expect(http.requests.map(\.request.timeoutInterval) == [10])
    }

    @Test("A redirect to a server that is down leads back, and isn't followed again")
    func failedRedirect() async throws {
        let redirect = SABRServer.Answer.parts([SABRServer.move(to: "https://\(elsewhere)/videoplayback")])
        let http = SABRServer([redirect, redirect, .media(media)])
        http.fail(elsewhere, with: .timedOut)
        #expect(try await segment(of: file(http)) == media)
        #expect(hosts(asked: http) == [first, elsewhere, first, second])
    }

    @Test("So does one to a server that doesn't have the video")
    func redirectWithoutTheVideo() async throws {
        let http = SABRServer([
            .parts([SABRServer.move(to: "https://\(elsewhere)/videoplayback")]),
            .parts([SABRServer.error("sabr.no_available_formats")]), .media(media),
        ])
        #expect(try await segment(of: file(http)) == media)
        #expect(hosts(asked: http) == [first, elsewhere, first])
    }

    @Test("A stream YouTube wants a new player answer for goes on with it, once")
    func renewed() async throws {
        let http = SABRServer([.parts([SABRServer.reload]), .media(media), .parts([SABRServer.reload])])
        let file = try file(http)
        let new = SABRStream.scripted([format], at: try #require(URL(string: "https://example.invalid/new")))
        file.stream.renews { new }
        #expect(try await segment(of: file) == media)
        #expect(http.requests.map(\.request.url?.path) == ["/videoplayback", "/new"])
        await #expect(throws: SABRAnswer.Refusal.streamEnded) { try await segment(of: file) }
        #expect(http.requests.count == 3)
    }

    @Test("One issued to IPv4 stays on it on the other server, and leaves it with an answer issued to IPv6")
    func ipVersion() async throws {
        let http = SABRServer([.media(media), .parts([SABRServer.reload]), .media(media)])
        http.fail(first, with: .timedOut)
        let old = try #require(URL(string: try address(on: first).absoluteString + "&ip=203.0.113.7"))
        let stream = SABRStream.scripted([format], at: old)
        let new = SABRStream.scripted(
            [format], at: try #require(URL(string: "https://example.invalid/new?ip=2001%3Adb8%3A%3A7")))
        stream.renews { new }
        let file = SABRFile(stream: stream, format: format, http: http, overIPv4: true)
        for _ in 0..<2 { #expect(try await segment(of: file) == media) }
        #expect(hosts(asked: http) == [first, second, second, "example.invalid"])
        #expect(http.requests.map(\.overIPv4) == [true, true, true, false])
    }

    @Test("An expired stream isn't asked for before it is renewed")
    func expired() async throws {
        let http = SABRServer([.media(media)])
        let stream = SABRStream.scripted(
            [format], at: try #require(URL(string: "https://example.invalid/old?expire=1000000000")))
        let new = SABRStream.scripted([format], at: try #require(URL(string: "https://example.invalid/new")))
        stream.renews { new }
        let file = SABRFile(stream: stream, format: format, http: http, overIPv4: false)
        #expect(try await segment(of: file) == media)
        #expect(http.requests.map(\.request.url?.path) == ["/new"])
    }
}

extension CurrentQueueStoreSharedSuites {
    @Suite("SABR stream that expires", .timeLimit(.minutes(1)))
    @MainActor
    struct SABRExpiryTests {
        private let videoId = "expiring"
        private let http = SABRServer()

        private func answer(at address: String) throws -> Result<PlayerInfo, any Error> {
            let formats = [
                SABRStream.format(137, height: 1080, "video/mp4; codecs=\"avc1.640028\""),
                SABRStream.format(140, "audio/mp4; codecs=\"mp4a.40.2\""),
            ]
            let header = try ScriptedMedia.data("indexed.m4a").prefix(764)
            for format in formats { http.serve(header: header, of: format) }
            return .success(
                PlayerInfo(
                    video: Video(id: videoId, title: "", channelTitle: ""),
                    sabr: .scripted(formats, at: try ScriptedMedia.remote(address)), captionTracks: [],
                    trackingURLs: nil, endCards: []))
        }

        @Test(
            "A stream that failed because it had expired is asked for from the same client again",
            arguments: [(true, [PlayerClient.iOSGoogleApp, .iOSGoogleApp]), (false, [.iOSGoogleApp, .visionOS])])
        func reload(hasExpired: Bool, asked: [PlayerClient]) async throws {
            let player = ScriptedPlayer(items: [.ready, .ready], http: http)
            let vm = player.vm
            await player.api.answerSABR(
                .iOSGoogleApp, with: try answer(at: hasExpired ? "google?expire=1000000000" : "google"))
            await player.api.answerSABR(.visionOS, with: try answer(at: "vision"))
            vm.load(video: PlaybackFixtures.video(videoId))
            let failed = try await player.statuses.item(1)
            await waitUntil { !vm.isLoading }
            vm.playingItem = failed

            vm.recoverFromPlaybackFailure(of: failed, error: nil, trigger: "failed to play to end")
            _ = try await player.statuses.item(2)
            await vm.session.exhaustiveRetryTask?.value
            #expect(await player.api.sabrRequests == asked)
            vm.close()
        }

        @Test("The sign-in's stream is renewed with the sign-in")
        func signIn() async throws {
            let player = ScriptedPlayer(items: [])
            let client = PlayerClient.tvSamsungSABR(
                version: TVSignIn.appVersion, signatureTimestamp: ScriptedMedia.playerScript.signatureTimestamp)
            await player.api.answerSABR(client, with: try answer(at: "tv"))
            let stream = try #require(try await player.vm.tvSignIn.sabrInfo(videoId: videoId).sabr)
            #expect(await stream.renew(after: stream.grant))
            #expect(await player.api.sabrRequests == [client, client])
        }
    }
}
