import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// What AVPlayer gets of a live SABR stream: a playlist that grows, and segments whose length nobody knows beforehand.

@Suite("Live server", .timeLimit(.minutes(1)))
@MainActor
struct LiveServerTests {
    private func server(
        _ http: LiveSABRServer, clock: PlaybackClock = PlaybackClock()
    ) async throws -> LiveServer {
        let stream = LiveSABRServer.stream
        let files = stream.formats.map { SABRFile(stream: stream, format: $0, http: http, overIPv4: false) }
        let timeline = LiveTimeline(upTo: try await files[1].liveHead(), segmentMs: 1000)
        return LiveServer(video: [files[0]], audio: files[1], timeline: timeline, clock: clock)
    }

    private func load(_ path: String, from item: AVPlayerItem) async throws -> (body: Data, status: Int) {
        let playlist = try #require((item.asset as? AVURLAsset)?.url)
        let url = try #require(URL(string: path, relativeTo: playlist))
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let (body, response) = try await URLSession.shared.data(for: request)
        return (body, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func text(_ path: String, from item: AVPlayerItem) async throws -> String {
        try #require(String(bytes: try await load(path, from: item).body, encoding: .utf8))
    }

    @Test("AVPlayer plays the stream from near its newest segment to its end")
    func plays() async throws {
        let server = try await server(LiveSABRServer(newest: 8))
        defer { server.stop() }
        let item = try #require(await server.startItem())
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        let ends = NotificationCenter.default.notifications(
            named: AVPlayerItem.didPlayToEndTimeNotification, object: item)
        player.play()
        for await _ in ends { break }
        #expect(item.status == .readyToPlay)
        #expect(item.presentationSize == CGSize(width: 128, height: 72))
        #expect(item.errorLog() == nil)
        #expect((item.accessLog()?.events.reduce(0) { $0 + $1.numberOfStalls } ?? 0) == 0)
        // It didn't start at the beginning, twelve seconds before the end.
        #expect(try #require(item.accessLog()?.events.first?.durationWatched) < 8)
        player.replaceCurrentItem(with: nil)
    }

    @Test("Each time the playlist is loaded it says how far the stream has got, or what it said before")
    func playlist() async throws {
        let http = try LiveSABRServer(newest: 2)
        let server = try await server(http)
        defer { server.stop() }
        let item = try #require(await server.startItem())
        #expect(try await text("0/media.m3u8", from: item).hasSuffix("\n3.m4s\n"))
        #expect(try await text("1/media.m3u8", from: item).hasSuffix("\n4.m4s\n"))
        http.fallSilent()
        #expect(try await text("0/media.m3u8", from: item).hasSuffix("\n4.m4s\n"))
    }

    @Test("What describes a track comes once, not with every segment")
    func segments() async throws {
        let server = try await server(LiveSABRServer(newest: 2))
        defer { server.stop() }
        let item = try #require(await server.startItem())
        let file = try ScriptedMedia.data("live-video.mp4")
        let start = try #require(file.firstRange(of: Data("moof".utf8))?.lowerBound) - 4
        #expect(try await load("0/init.mp4", from: item).body == file.prefix(start))
        let segment = try await load("0/0.m4s", from: item).body
        #expect(segment.count > 100 && file[start...].starts(with: segment))
    }

    @Test("A segment that stops on the way isn't taken for a whole one")
    func cutOff() async throws {
        let http = try LiveSABRServer(newest: 2)
        let server = try await server(http)
        defer { server.stop() }
        let item = try #require(await server.startItem())
        http.breakOff()
        await #expect(throws: URLError.self) { try await load("0/0.m4s", from: item) }
    }

    @Test("The wait for a segment that isn't there yet doesn't make the connection look slow")
    func transferred() async throws {
        let clock = ScriptedClock(passing: [])
        let http = try LiveSABRServer(newest: 2) { half in clock.advance(by: .seconds(half == 0 ? 5 : 1)) }
        let server = try await server(http, clock: clock.clock)
        defer { server.stop() }
        let item = try #require(await server.startItem())
        #expect(server.transferred == Transferred())
        let segment = try await load("0/0.m4s", from: item).body
        let transferred = try #require(server.transferred)
        #expect(transferred.seconds == 1)
        #expect((1..<Int64(segment.count)).contains(transferred.bytes))
    }

    @Test("Unknown paths and segments that aren't there are not found", arguments: ["0/99.m4s", "2/init.mp4", "x"])
    func notFound(path: String) async throws {
        let server = try await server(LiveSABRServer(newest: 2))
        defer { server.stop() }
        let item = try #require(await server.startItem())
        #expect(try await load(path, from: item).status == 404)
    }
}
