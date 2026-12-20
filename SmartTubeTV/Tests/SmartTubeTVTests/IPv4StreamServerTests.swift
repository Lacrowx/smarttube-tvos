import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// Segments AVPlayer can't load itself: what the local server passes on, and which streams use it.

@Suite("IPv4 stream server", .timeLimit(.minutes(1)))
struct IPv4StreamServerTests {
    private static let segment = "https://rr4---sn-aaaa.googlevideo.com/videoplayback/ip/203.0.113.7/sq/1/file/seg.ts"
    private let http = ScriptedMediaHTTP()

    private func runningServer() async throws -> IPv4StreamServer {
        let server = IPv4StreamServer(headers: StreamHeaders(userAgent: "test", fromYouTubePage: true), http: http)
        try #require(await server.start())
        return server
    }

    private func load(_ url: URL, range: String? = nil) async throws -> (body: Data, response: HTTPURLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(range, forHTTPHeaderField: "Range")
        let (body, response) = try await URLSession.shared.data(for: request)
        return (body, try #require(response as? HTTPURLResponse))
    }

    @Test("A segment is passed on whole, asked for with the stream's headers and AVPlayer's range")
    func passesASegmentOn() async throws {
        let server = try await runningServer()
        defer { server.stop() }
        let url = try #require(URL(string: Self.segment))
        http.answer(url, status: 206, with: Data("a whole segment".utf8))

        let (body, response) = try await load(server.address(of: url), range: "bytes=0-14")
        #expect(String(bytes: body, encoding: .utf8) == "a whole segment")
        #expect(response.statusCode == 206)
        #expect(response.value(forHTTPHeaderField: "Content-Type") == "video/mp2t")

        let request = try #require(http.requestsOverIPv4.first)
        #expect(request.url == url)
        #expect(request.value(forHTTPHeaderField: "Range") == "bytes=0-14")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "test")
        #expect(request.value(forHTTPHeaderField: "Origin") == "https://www.youtube.com")
    }

    @Test("A refusal reaches AVPlayer as one, for its recovery")
    func passesARefusalOn() async throws {
        let server = try await runningServer()
        defer { server.stop() }
        let url = try #require(URL(string: Self.segment))
        http.answer(url, status: 403, with: Data())
        #expect(try await load(server.address(of: url)).response.statusCode == 403)
    }

    @Test("Only stream servers are asked")
    func otherHosts() async throws {
        let server = try await runningServer()
        defer { server.stop() }
        let segment = server.address(of: try #require(URL(string: Self.segment)))
        let other = try #require(
            URL(string: segment.absoluteString.replacingOccurrences(of: ".googlevideo.com", with: ".invalid")))
        #expect(try await load(other).response.statusCode == 404)
        #expect(http.requestsOverIPv4.isEmpty)
    }

    @Test("A playlist's segments lead to the server, its other lines stay")
    func localizesAPlaylist() async throws {
        let server = try await runningServer()
        defer { server.stop() }
        let playlist = "#EXTM3U\n#EXTINF:5.0,\n\(Self.segment)\n"
        let local = server.address(of: try #require(URL(string: Self.segment))).absoluteString
        #expect(local.hasPrefix("http://127.0.0.1:"))
        #expect(local.hasSuffix("/rr4---sn-aaaa.googlevideo.com/videoplayback/ip/203.0.113.7/sq/1/file/seg.ts"))
        #expect(server.localized(playlist: playlist) == "#EXTM3U\n#EXTINF:5.0,\n\(local)\n")

        let start = "#EXT-X-MAP:URI=\"\(Self.segment)\""
        #expect(server.localized(playlist: start) == "#EXT-X-MAP:URI=\"\(local)\"")
    }

    @Test("Subtitles, which aren't on a stream server, are left to AVPlayer")
    func leavesSubtitles() async throws {
        let server = try await runningServer()
        defer { server.stop() }
        let playlist = "#EXTM3U\n#EXTINF:19.0,\nhttps://www.youtube.com/api/timedtext?v=x&fmt=vtt\n"
        #expect(server.localized(playlist: playlist) == playlist)
    }
}

extension CurrentQueueStoreSharedSuites {
    @Suite("Streams over IPv4", .timeLimit(.minutes(1)))
    @MainActor
    struct StreamsOverIPv4Tests {
        private let videoId = "ipv4"
        private let segment = URL(string: "https://rr4---sn-aaaa.googlevideo.com/seg.ts")!

        private func playing(
            _ route: PlayerRoute, then: [ScriptedItemStatuses.Outcome] = [],
            onlyOverIPv4: @escaping @Sendable (URL) -> Bool = { _ in false }
        ) async throws -> ScriptedPlayer {
            let player = ScriptedPlayer(items: [.ready] + then, decoding: route.codecs)
            player.stopTimeUpdates()
            await player.api.onlyOverIPv4(onlyOverIPv4)
            try await route.prepare(player, videoId: videoId)
            player.vm.load(video: PlaybackFixtures.video(videoId))
            await player.vm.session.loadTask?.value
            await waitUntil { !player.vm.isLoading }
            return player
        }

        @Test("AVPlayer loads every other stream itself")
        func usualStream() async throws {
            let player = try await playing(.clientHLS)
            let stream = try #require(player.vm.session.stream)
            #expect(stream.hls != nil)
            #expect(stream.helper == nil)
            player.vm.close()
        }

        @Test("Another client's stream brings the server, which ends with it")
        func clientStream() async throws {
            let player = try await playing(.clientHLS) { $0.lastPathComponent == "visionos.m3u8" }
            let server = try #require(player.vm.session.stream?.helper as? IPv4StreamServer)
            #expect(server.address(of: segment) != segment)
            player.vm.close()
            #expect(server.address(of: segment) == segment)
        }

        @Test("The server goes on through a quality pick")
        func qualityPick() async throws {
            let player = try await playing(.regular, then: [.ready]) { $0.isFileURL }
            let server = try #require(player.vm.session.stream?.helper as? IPv4StreamServer)
            player.vm.selectFormat(ScriptedMedia.h264(720, url: try ScriptedMedia.remote("720.mp4")))
            _ = try await player.statuses.item(2)
            await waitUntil { !player.vm.isQualityChangePending }

            #expect(player.vm.session.stream?.helper === server)
            #expect(server.address(of: segment) != segment)
            player.vm.close()
        }
    }
}
