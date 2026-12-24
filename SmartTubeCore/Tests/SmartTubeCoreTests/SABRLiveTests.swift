import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - Live SABR streams
//
// The answers are cut from YouTube's own.

private func bytes(_ hex: String) -> Data {
    let digits = Array(hex)
    return Data(stride(from: 0, to: digits.count, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) })
}

@Suite("Live SABR streams")
struct SABRLiveTests {
    private static let live = #"""
        {"playabilityStatus": {"status": "OK"}, "videoDetails": {"title": "Live", "isLive": true},
         "streamingData": {
           "serverAbrStreamingUrl": "https://example.com/abr", "hlsManifestUrl": "https://example.com/hls",
           "adaptiveFormats": [
             {"itag": 137, "mimeType": "video/mp4; codecs=\"avc1.640028\"", "height": 1080, "fps": 30,
              "qualityLabel": "1080p", "targetDurationSec": 5},
             {"itag": 140, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"", "targetDurationSec": 5}]},
         "playerConfig": {"mediaCommonConfig": {"mediaUstreamerRequestConfig": {"videoPlaybackUstreamerConfig": "AA"}}}}
        """#

    private func stream(_ answer: String = live) async throws -> SABRStream? {
        try await answeringAPI(ResponseJournal(folder: nil), answer: answer)
            .fetchSABRInfo(videoId: "v", client: .iOSGoogleApp).sabr
    }

    @Test("a live video's answer has the stream, with the length of its segments")
    func reads() async throws {
        let stream = try #require(try await stream())
        #expect(stream.liveSegmentMs == 5000)
        #expect(stream.formats.map(\.id.itag) == [137, 140])
        #expect(stream.formats.map(\.id.lastModified) == [nil, nil])
    }

    @Test("one that has ended but isn't a regular video yet has none")
    func ended() async {
        let ended = Self.live.replacingOccurrences(of: "\"isLive\": true", with: "\"isLive\": false")
        await #expect(throws: APIError.self) { try await stream(ended) }
    }

    @Test("one that can't be rewound has none, only its HLS stream")
    func withoutRewinding() async throws {
        func answer(isRewindable: Bool) async throws -> PlayerInfo {
            let json = Self.live.replacingOccurrences(
                of: "\"isLive\": true", with: "\"isLive\": true, \"isLiveDvrEnabled\": \(isRewindable)")
            return try await answeringAPI(ResponseJournal(folder: nil), answer: json)
                .fetchSABRInfo(videoId: "v", client: .iOSGoogleApp)
        }
        let info = try await answer(isRewindable: false)
        #expect(info.sabr == nil)
        #expect(info.isLiveNow)
        #expect(info.hlsURL?.absoluteString == "https://example.com/hls")
        #expect(try await answer(isRewindable: true).sabr != nil)
    }

    @Test("a segment is asked for by its time, with only the audio reported as buffered")
    func request() async throws {
        let stream = try #require(try await stream())
        let body = try #require(ProtobufMessage(stream.body(for: .moment(ms: 42_838_166), of: stream.formats[0])))
        #expect(body.message(1)?.number(28) == 42_838_166)
        #expect(body.message(17)?.number(1) == 137)
        #expect(body.message(17)?.number(2) == nil)
        #expect(body.message(3)?.message(1)?.number(1) == 140)
    }

    @Test("a segment without a length ends where the answer says so")
    func answer() async throws {
        let format = try #require(try await stream()).formats[0]
        var answer = SABRAnswer(to: .moment(ms: 1), of: format)
        // Header 0 for itag 137, segment 8568, then six bytes in two parts, and the end.
        let data = bytes("140d080018890148f8426a03088901" + "150400a1a2a3" + "150400a4a5a6" + "160100")
        #expect(
            answer.media(in: data) == [
                .begins(length: nil), .bytes(Data([0xA1, 0xA2, 0xA3])), .bytes(Data([0xA4, 0xA5, 0xA6])), .ends,
            ])
    }

    @Test("says how far the stream has got, and whether that is its end")
    func head() async throws {
        let format = try #require(try await stream()).formats[1]
        for (highestMs, isWhole) in [(42_855_666, false), (42_865_666, true)] {
            var head = Data()
            let fields = [
                (3, 8574), (4, 42_865_666), (12, 7_000_000), (13, 1_000_000), (14, highestMs * 1000), (15, 1_000_000),
            ]
            for (field, value) in fields { head.appendVarintField(fieldNumber: field, value: value) }
            var answer = SABRAnswer(to: .liveHead, of: format)
            #expect(answer.media(in: Data([31, UInt8(head.count)]) + head).isEmpty)
            #expect(answer.liveHead == .init(startMs: 42_865_666, earliestMs: 7000, isWhole: isWhole))
        }
    }
}

@Suite("Live timeline")
struct LiveTimelineTests {
    private func head(_ startMs: Int, from earliestMs: Int = 0, isWhole: Bool = false) -> SABRStream.LiveHead {
        .init(startMs: startMs, earliestMs: earliestMs, isWhole: isWhole)
    }

    @Test("A young stream has all its segments; they are asked for by the middle of each")
    func youngStream() {
        let timeline = LiveTimeline(upTo: head(12_666), segmentMs: 5000)
        #expect(
            timeline.playlist == """
                #EXTM3U
                #EXT-X-VERSION:7
                #EXT-X-TARGETDURATION:5
                #EXT-X-MEDIA-SEQUENCE:0
                #EXT-X-INDEPENDENT-SEGMENTS
                #EXT-X-MAP:URI="init.mp4"
                #EXTINF:5.00000,
                0.m4s
                #EXTINF:5.00000,
                1.m4s
                #EXTINF:5.00000,
                2.m4s

                """)
        #expect(timeline.piece(0) == .moment(ms: 5166))
        #expect(timeline.piece(2) == .moment(ms: 15_166))
        #expect(timeline.newest == .moment(ms: 15_166))
        #expect(timeline.piece(3) == nil)
    }

    @Test("A new segment keeps the others' numbers, and is asked for where it really starts")
    func advances() {
        var timeline = LiveTimeline(upTo: head(10_000), segmentMs: 5000)
        timeline.advance(to: head(15_138))
        #expect(timeline.piece(2) == .moment(ms: 12_500))
        #expect(timeline.piece(3) == .moment(ms: 17_638))
        timeline.advance(to: head(25_138))
        #expect(timeline.piece(4) == .moment(ms: 22_638))
        #expect(timeline.piece(5) == .moment(ms: 27_638))
        #expect(timeline.piece(6) == nil)
    }

    @Test("Only the last hour can be watched, and nothing YouTube no longer has")
    func window() {
        var timeline = LiveTimeline(upTo: head(10_000_000), segmentMs: 5000)
        #expect(timeline.piece(0) == .moment(ms: 6_402_500))
        #expect(timeline.piece(720) == timeline.newest)
        timeline.advance(to: head(10_005_000))
        #expect(timeline.piece(0) == nil)
        #expect(timeline.playlist.contains("#EXT-X-MEDIA-SEQUENCE:1\n"))
        #expect(timeline.newest == timeline.piece(721))
        #expect(LiveTimeline(upTo: head(10_000_000, from: 9_990_000), segmentMs: 5000).piece(3) == nil)
    }

    @Test("The playlist ends once the stream stands still and nothing is held back")
    func ends() {
        var timeline = LiveTimeline(upTo: head(10_000), segmentMs: 5000)
        timeline.advance(to: head(10_000))
        #expect(!timeline.playlist.contains("#EXT-X-ENDLIST"))
        timeline.advance(to: head(15_000, isWhole: true))
        #expect(!timeline.playlist.contains("#EXT-X-ENDLIST"))
        timeline.advance(to: head(15_000, isWhole: true))
        #expect(timeline.playlist.hasSuffix("#EXT-X-ENDLIST\n"))
    }
}

@Suite("Live segment start")
struct LiveSegmentStartTests {
    private static func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        [0, 0, 0, UInt8(8 + payload.count)] + Array(type.utf8) + payload
    }

    @Test("What describes the tracks is taken out, however the bytes arrive", arguments: [1, 7, 1000])
    func splits(step: Int) {
        let description = Self.box("ftyp", [1, 2]) + Self.box("moov", [3, 4, 5])
        let media = Self.box("moof", [6]) + Self.box("mdat", [7, 8])
        let segment = description + media
        var start = LiveSegmentStart()
        var passedOn = Data()
        for index in stride(from: 0, to: segment.count, by: step) {
            passedOn += start.media(in: Data(segment[index..<min(segment.count, index + step)]))
        }
        #expect(start.initSegment == Data(description))
        #expect(passedOn == Data(media))
    }
}
