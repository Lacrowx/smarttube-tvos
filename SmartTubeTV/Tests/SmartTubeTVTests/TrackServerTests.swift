import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// What AVPlayer gets from the track server: playlists, init segments, and segments passed on while they arrive.

@Suite("Track server", .timeLimit(.minutes(1)))
struct TrackServerTests {
    /// Delivers what the test sends it.
    private struct ScriptedSource: SegmentSource {
        let pieces: AsyncThrowingStream<Data, any Error>
        let lengths = [11, 4]
        func deliver(_ number: Int, to receive: (Data) async throws -> Void) async throws {
            for try await piece in pieces { try await receive(piece) }
        }
    }

    private let pieces: AsyncThrowingStream<Data, any Error>
    private let sender: AsyncThrowingStream<Data, any Error>.Continuation

    init() { (pieces, sender) = AsyncThrowingStream.makeStream() }

    private func server(startSeconds: Double? = nil) -> TrackServer {
        let format = VideoFormat(
            label: "1080p", width: 1920, height: 1080, fps: 30, mimeType: "video/mp4; codecs=\"avc1.640028\"",
            url: nil, bitrate: 4000)
        let video = StreamTrack(
            codecs: "avc1.640028", peakBitrate: 5000, averageBitrate: 4000, playlist: "the video's playlist",
            segments: StreamTrack.Segments(
                initSegment: Data([1, 2, 3]), lengths: [11, 4], source: ScriptedSource(pieces: pieces)))
        let audioIndex = DASHSegmentIndex(
            initLength: 10, segments: [DASHSegmentIndex.Segment(offset: 10, length: 500, duration: 5)])
        let audio = StreamTrack(
            file: URL(string: "https://example.invalid/audio")!, index: audioIndex, codecs: "mp4a.40.2")
        return TrackServer(
            video: [VideoTrack(format: format, width: 1920, height: 1080, frameRate: 30, track: video)],
            audio: TrackServer.Audio(audio, channels: 2), startSeconds: startSeconds)
    }

    private func load(_ path: String, from playlist: URL) async throws -> (body: Data, response: HTTPURLResponse) {
        let url = try #require(URL(string: path, relativeTo: playlist))
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let (body, response) = try await URLSession.shared.data(for: request)
        return (body, try #require(response as? HTTPURLResponse))
    }

    @Test("The multivariant playlist names each track's, and where to start")
    func playlists() async throws {
        let server = server(startSeconds: 61.5)
        let address = try #require(await server.start())
        defer { server.stop() }
        let multivariant = try await load("multivariant.m3u8", from: address)
        #expect(multivariant.response.value(forHTTPHeaderField: "Content-Type") == "application/vnd.apple.mpegurl")
        let text = try #require(String(bytes: multivariant.body, encoding: .utf8))
        #expect(text.contains("\n0/media.m3u8\n"))
        #expect(text.contains("URI=\"1/media.m3u8\""))
        #expect(text.contains("#EXT-X-START:TIME-OFFSET=61.500,PRECISE=YES"))

        #expect(try await load("0/media.m3u8", from: address).body == Data("the video's playlist".utf8))
        let audio = try #require(String(bytes: try await load("1/media.m3u8", from: address).body, encoding: .utf8))
        #expect(audio.contains("#EXT-X-BYTERANGE:500@10\nhttps://example.invalid/audio"))
    }

    @Test("A WebM file's playlist entry has the exact numbers of its index")
    func webMTrack() throws {
        var index = WebMIndex()
        index.durationMs = 9000
        index.width = 3840
        index.height = 2160
        index.frameRate = 30_000 / 1001
        index.cues = [WebMIndex.Cue(timeMs: 0, position: 0), WebMIndex.Cue(timeMs: 5000, position: 10_000_000)]
        let file = StreamFile(url: URL(filePath: "/dev/null"), userAgent: "test", http: ScriptedMediaHTTP())
        let segments = FileSegments(file: file, ranges: [0...9_999_999, 10_000_000...15_999_999])
        let format = VideoFormat(
            label: "2160p", width: 3840, height: 2160, fps: 30, mimeType: "video/webm; codecs=\"vp9\"", url: nil,
            bitrate: 14_000_000)
        let video = VideoTrack(webM: index, format: format, hdr: false, segments: segments)
        let variant = video.variant(uri: "0/media.m3u8")
        #expect((variant.width, variant.height) == (3840, 2160))
        #expect(abs(variant.frameRate - 29.970) < 0.001)
        #expect((variant.peakBitrate, variant.averageBitrate) == (16_000_000, 14_000_000))
        #expect(video.track.playlist.contains("#EXTINF:5.00000,\n0.m4s\n#EXTINF:4.00000,\n1.m4s\n"))
    }

    @Test func initSegment() async throws {
        let server = server()
        let address = try #require(await server.start())
        defer { server.stop() }
        let (body, response) = try await load("0/init.mp4", from: address)
        #expect(body == Data([1, 2, 3]))
        #expect(response.value(forHTTPHeaderField: "Content-Type") == "video/mp4")
    }

    @Test(arguments: ["2/media.m3u8", "1/init.mp4", "1/0.m4s", "0/2.m4s", "nothing", "0/media.m3u8/x"])
    func unknownPathsAreNotFound(path: String) async throws {
        let server = server()
        let address = try #require(await server.start())
        defer { server.stop() }
        #expect(try await load(path, from: address).response.statusCode == 404)
    }

    @Test("AVPlayer gets the first bytes of a segment before the last ones are there")
    func passesASegmentOn() async throws {
        let server = server()
        let address = try #require(await server.start())
        defer { server.stop() }
        sender.yield(Data("first".utf8))
        let response = try await URLSession.shared.streamedResponse(for: URLRequest(url: segment(of: address)))
        #expect(response.head.statusCode == 200)
        #expect(response.head.expectedContentLength == 11)
        var body = Data()
        for try await piece in response.body {
            body += piece
            guard body == Data("first".utf8) else { continue }
            sender.yield(Data(", last".utf8))
            sender.finish()
        }
        #expect(body == Data("first, last".utf8))
    }

    @Test("A segment that stops on the way isn't taken for a whole one")
    func cutOff() async throws {
        let server = server()
        let address = try #require(await server.start())
        defer { server.stop() }
        sender.yield(Data("first".utf8))
        sender.finish(throwing: URLError(.networkConnectionLost))
        await #expect(throws: URLError.self) { try await load("0/0.m4s", from: address) }
    }

    @Test(
        "AVPlayer asks again for a segment while the network or the server fails, and stops for one that is gone",
        arguments: [
            (URLError(.networkConnectionLost) as any Error, 502), (StreamFile.HTTPRefusal(status: 503), 502),
            (StreamFile.HTTPRefusal(status: 404), 410), (URLError(.badServerResponse), 410),
        ])
    func refused(error: any Error, status: Int) async throws {
        let server = server()
        let address = try #require(await server.start())
        defer { server.stop() }
        sender.finish(throwing: error)
        #expect(try await load("0/0.m4s", from: address).response.statusCode == status)
    }

    @Test("The download ends when AVPlayer closes the connection")
    func abandoned() async throws {
        let server = server()
        let address = try #require(await server.start())
        defer { server.stop() }
        let (ended, end) = AsyncStream<Void>.makeStream()
        sender.onTermination = { _ in end.finish() }
        sender.yield(Data("first".utf8))
        do {
            let response = try await URLSession.shared.streamedResponse(for: URLRequest(url: segment(of: address)))
            #expect(response.head.statusCode == 200)
        }
        for await _ in ended {}
    }

    /// Never delivers anything.
    private struct SilentSource: SegmentSource {
        let gate: Gate
        let lengths = [11, 4]
        func deliver(_ number: Int, to receive: (Data) async throws -> Void) async throws {
            await gate.pass("asked")
            for await _ in AsyncStream<Void>.makeStream().stream {}
            throw CancellationError()
        }
    }

    @Test("A segment AVPlayer gave up twice without getting a byte is reported")
    func silence() async throws {
        let gates = [Gate(), Gate()]
        let format = VideoFormat(label: "1080p", width: 1920, height: 1080, fps: 30, mimeType: "video/mp4")
        // Two qualities: AVPlayer tries the same part of the video in another one.
        let video = gates.map { gate in
            VideoTrack(
                format: format, width: 1920, height: 1080, frameRate: 30,
                track: StreamTrack(
                    codecs: "avc1.640028", peakBitrate: 5000, averageBitrate: 4000, playlist: "",
                    segments: StreamTrack.Segments(
                        initSegment: Data(), lengths: [11, 4], source: SilentSource(gate: gate))))
        }
        let server = TrackServer(video: video, audio: TrackServer.Audio(video[0].track, channels: 2))
        let address = try #require(await server.start())
        defer { server.stop() }
        for (track, gate) in gates.enumerated() {
            let request = Task { try await load("\(track)/0.m4s", from: address) }
            await gate.arrival(at: "asked")
            request.cancel()
        }
        for await _ in try #require(server.silence) { break }
    }

    private func segment(of address: URL) -> URL {
        address.deletingLastPathComponent().appending(path: "0/0.m4s")
    }
}
