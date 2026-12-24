import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// A SABR stream whose server fails goes on from another one.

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
}
