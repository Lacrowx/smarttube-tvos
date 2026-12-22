import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// How the pieces of a SABR stream's file are asked for and passed on.

@Suite("SABR file", .timeLimit(.minutes(1)))
struct SABRFileTests {
    private static let h264 = "video/mp4; codecs=\"avc1.640028\""
    private static let first = SABRStream.Piece.segment(SABRStream.Segment(number: 1, startMs: 0, durationMs: 5000))
    private let media = Data(0..<100)

    private func file(
        _ http: SABRServer, _ format: SABRStream.Format = SABRStream.format(1, height: 1080, h264),
        overIPv4: Bool = false
    ) -> SABRFile {
        SABRFile(stream: .scripted([format]), format: format, http: http, overIPv4: overIPv4)
    }

    private func firstSegment(of file: SABRFile) async throws -> Data {
        var bytes = Data()
        try await file.deliver(Self.first) { bytes += $0 }
        return bytes
    }

    @Test("A segment comes whole, over the connection the stream was issued to", arguments: [false, true])
    func segment(overIPv4: Bool) async throws {
        let http = SABRServer([.media(media)])
        #expect(try await firstSegment(of: file(http, overIPv4: overIPv4)) == media)
        #expect(http.requests.map(\.overIPv4) == [overIPv4])
    }

    @Test(
        "A segment that breaks off is asked for again, and only what was missing is passed on",
        arguments: [true, false])
    func brokenConnection(losesConnection: Bool) async throws {
        let http = SABRServer([
            .media(media, sent: 35, losesConnection: losesConnection), .media(media, sent: 20, losesConnection: true),
            .media(media),
        ])
        #expect(try await firstSegment(of: file(http)) == media)
        #expect(http.requests.count == 3)
    }

    @Test("A stream that has moved is asked at its new address")
    func moved() async throws {
        let http = SABRServer([.parts([SABRServer.move(to: "https://example.invalid/new")]), .media(media)])
        #expect(try await firstSegment(of: file(http)) == media)
        #expect(http.requests.map(\.request.url?.path) == ["/sabr", "/new"])
    }

    @Test("Once a stream has moved, the rest of it and its other files are asked for at the new address")
    func staysMoved() async throws {
        let http = SABRServer([
            .parts([SABRServer.move(to: "https://example.invalid/new")]), .media(media), .media(media), .media(media),
        ])
        let stream = SABRStream.scripted([SABRStream.format(1, height: 1080, Self.h264)])
        let file = SABRFile(stream: stream, format: stream.formats[0], http: http, overIPv4: false)
        let other = SABRFile(
            stream: stream, format: SABRStream.format(2, height: 720, Self.h264), http: http, overIPv4: false)
        for file in [file, file, other] { #expect(try await firstSegment(of: file) == media) }
        #expect(http.requests.map(\.request.url?.path) == ["/sabr", "/new", "/new", "/new"])
    }

    @Test("A connection lost after the end of a segment costs nothing, but a file's header has to come whole")
    func lostAfterTheEnd() async throws {
        let http = SABRServer([.media(media, losesConnection: true)])
        #expect(try await firstSegment(of: file(http)) == media)
        #expect(http.requests.count == 1)

        let format = SABRStream.format(1, height: 1080, Self.h264)
        let header = SABRServer([.header(media, losesConnection: true)])
        header.serve(header: media, of: format)
        #expect(try await file(header, format).header() == media)
        #expect(header.requests.count == 2)
    }

    @Test("A segment of another length than the file's index lists isn't passed on")
    func wrongLength() async throws {
        let http = SABRServer([.media(media)])
        let segment = SABRStream.Segment(number: 1, startMs: 0, durationMs: 5000)
        let segments = SABRSegments(file: file(http), segments: [segment], lengths: [media.count + 1])
        var received = Data()
        await #expect(throws: URLError(.badServerResponse)) { try await segments.deliver(0) { received += $0 } }
        #expect(received.isEmpty)
        #expect(http.requests.count == 1)
    }

    @Test("Asks again after the wait YouTube names, but not forever")
    func pauses() async throws {
        let pause = SABRServer.Answer.parts([SABRServer.pause(milliseconds: 1)])
        let http = SABRServer([pause, pause, .media(media)])
        #expect(try await firstSegment(of: file(http)) == media)

        let stubborn = SABRServer(Array(repeating: pause, count: 10))
        await #expect(throws: SABRAnswer.Refusal.retry(afterMs: 1)) { try await firstSegment(of: file(stubborn)) }
        #expect(stubborn.requests.count == 4)
    }

    @Test("A file that can be had elsewhere follows a move, but doesn't wait out anything else")
    func hasAlternative() async throws {
        let move = SABRServer.Answer.parts([SABRServer.move(to: "https://example.invalid/new")])
        let http = SABRServer([move, .media(media, sent: 35, losesConnection: true)])
        var file = file(http)
        file.hasAlternative = true
        var received = Data()
        await #expect(throws: URLError(.networkConnectionLost)) {
            try await file.deliver(Self.first) { received += $0 }
        }
        #expect(received == media.prefix(35))
        #expect(http.requests.count == 2)
        #expect(http.requests.allSatisfy { $0.request.timeoutInterval <= 3 })
    }

    private static let final: [(SABRServer.Answer, String)] = [
        (.parts([SABRServer.pause(milliseconds: 60_000)]), "a wait longer than AVPlayer's"),
        (.parts([SABRServer.protection(3)]), "an attestation"), (.parts([]), "an answer without anything"),
        (.refused(status: 410), "a status that won't change"),
    ]

    @Test("Doesn't ask again after what won't change", arguments: Self.final.indices)
    func refused(index: Int) async throws {
        let http = SABRServer([Self.final[index].0])
        await #expect(throws: (any Error).self, "\(Self.final[index].1)") { try await firstSegment(of: file(http)) }
        #expect(http.requests.count == 1)
    }

    @Test("A stream that will ask for an attestation isn't started, but one already playing plays what comes")
    func attestationAhead() async throws {
        let format = SABRStream.format(1, height: 1080, Self.h264)
        let http = SABRServer()
        http.serve(header: media, of: format)
        #expect(try await file(http, format).header() == media)
        http.stopAfterAMinute(SABRServer.address)
        await #expect(throws: SABRAnswer.Refusal.attestationRequired) { try await file(http, format).header() }

        let playing = SABRServer([.media(media)])
        playing.stopAfterAMinute(SABRServer.address)
        #expect(try await firstSegment(of: file(playing)) == media)
    }

    @Test("The track of an MP4 file has the segments its header lists")
    func mp4Track() async throws {
        let format = SABRStream.format(1, height: 1080, fps: 24, Self.h264)
        let http = SABRServer()
        // Its index: four segments, of 889 + 964 bytes the first three, of 885 + 1820 the last.
        http.serve(header: try await ScriptedMedia.data("indexed.m4a").prefix(764), of: format)
        let video = try #require(try await file(http, format).videoTrack())
        let segments = try #require(video.track.segments)
        #expect(segments.lengths == [1853, 1853, 1853, 2705])
        #expect(segments.initSegment.count == 676)
        #expect(segments.webM == nil)
        #expect((video.width, video.height, video.track.codecs) == (1920, 1080, "avc1.640028"))
        #expect(video.track.playlist.contains("#EXT-X-MAP:URI=\"init.mp4\""))
        #expect(video.track.playlist.contains("\n3.m4s\n"))
    }

    @Test("The last segment of a WebM file goes up to the length the player answer names")
    func webMTrack() async throws {
        let webM = try await ScriptedMedia.data("video.webm")
        guard case .complete(let index) = WebMIndex.parse([UInt8](webM)) else {
            Issue.record("the fixture has no index")
            return
        }
        let start = try #require(index.segments.first?.start)
        let format = SABRStream.format(
            1, height: 360, "video/webm; codecs=\"vp9\"", length: Int64(webM.count))
        let http = SABRServer()
        http.serve(header: webM.prefix(Int(start)), of: format)
        let video = try #require(try await file(http, format).videoTrack())
        let source = try #require(video.track.segments?.source)
        #expect(source.lengths.count == index.segments.count)
        #expect(source.lengths.reduce(0, +) == webM.count - Int(start))
        #expect(video.track.segments?.webM == index)
    }
}
