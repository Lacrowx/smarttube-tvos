import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - SABR streams
//
// The expected requests were encoded with another implementation of the protocol.

private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

private func bytes(_ hex: String) -> Data {
    let digits = Array(hex)
    return Data(stride(from: 0, to: digits.count, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) })
}

private let videoFormat = SABRStream.Format(
    id: SABRStream.FormatID(itag: 701, lastModified: 1_700_000_000_000_001, tags: nil),
    description: VideoFormat(
        label: "2160p60 HDR", width: 3840, height: 2160, fps: 60,
        mimeType: "video/mp4; codecs=\"av01.0.13M.10.0.110.09.16.09.0\""))
private let audioFormat = SABRStream.Format(
    id: SABRStream.FormatID(itag: 140, lastModified: 1_700_000_000_000_002, tags: "CgcK"),
    description: VideoFormat(label: "tiny", width: 0, height: 0, fps: 30, mimeType: "audio/mp4"))

@Suite("SABR requests")
struct SABRRequestTests {
    private let stream = SABRStream(
        url: URL(string: "https://example.com/videoplayback?expire=1")!, formats: [videoFormat, audioFormat],
        client: .iOSProducer, configuration: Data("config".utf8))
    private let client =
        "9a013c0a3a62054170706c656a0a6950686f6e6531362c3280015c8a0109302e3134372e3934359201066950686f6e659a010c31382e332e322e3232443832"
    private let videoID = "08bd05108180f9c0c1c48203"
    private let audioID = "088c01108280f9c0c1c482031a044367634b"

    @Test("a video segment: everything else, and all audio, is reported as buffered")
    func videoSegment() {
        let segment = SABRStream.Segment(number: 2, startMs: 6840, durationMs: 3320)
        #expect(
            hex(stream.body(for: .segment(segment), of: videoFormat))
                == "0a24e001b442c00200b2021a0a060802100178010a060804100178010a060808100178012803"
                + "120c\(videoID)1212\(audioID)"
                + "1a370a12\(audioID)1000188080808080808008200128ffffffff07320e080010808080808080800818e807"
                + "1a210a0c\(videoID)100018b835200128013208080010b83518e807"
                + "1a330a0c\(videoID)10b04f18d0b0ffffffffff07200328ffffffff07320f08b04f10d0b0ffffffffff0718e807"
                + "2a06636f6e666967820112\(audioID)8a010c\(videoID)\(client)")
    }

    @Test("a file's header: every segment is reported as buffered, but no file as opened")
    func header() {
        #expect(
            hex(stream.body(for: .header, of: videoFormat))
                == "0a23e00100c00200b2021a0a060802100178010a060804100178010a060808100178012803"
                + "1a370a12\(audioID)1000188080808080808008200128ffffffff07320e080010808080808080800818e807"
                + "1a310a0c\(videoID)1000188080808080808008200128ffffffff07320e080010808080808080800818e807"
                + "2a06636f6e666967820112\(audioID)8a010c\(videoID)\(client)")
    }

    @Test(
        "HDR is announced only for an HDR file, or YouTube refuses the SDR one",
        arguments: [
            ("video/webm; codecs=\"vp9.2\"", true), ("video/webm; codecs=\"vp9\"", false),
            ("video/mp4; codecs=\"av01.0.12M.08\"", false), ("video/mp4; codecs=\"avc1.64002A\"", false),
        ])
    func announcesHDR(mimeType: String, isHDR: Bool) {
        let format = SABRStream.Format(
            id: videoFormat.id,
            description: VideoFormat(label: "", width: 0, height: 0, fps: 60, mimeType: mimeType))
        let decoders = "b2021a0a060802100178010a060804100178010a06080810017801"
        #expect(hex(stream.body(for: .header, of: format)).contains(decoders + (isHDR ? "2803" : "2800")))
    }

    @Test("the first audio segment is asked for without any video")
    func audioSegment() {
        let segment = SABRStream.Segment(number: 1, startMs: 0, durationMs: 10_000)
        #expect(
            hex(stream.body(for: .segment(segment), of: audioFormat))
                == "0a07e0018827c002011212\(audioID)"
                + "1a390a12\(audioID)10904e18f0b1ffffffffff07200228ffffffff07320f08904e10f0b1ffffffffff0718e807"
                + "2a06636f6e666967820112\(audioID)\(client)")
    }

    @Test("goes to the stream's address by POST, as the app the stream was issued to")
    func envelope() {
        let request = stream.request(for: .header, of: videoFormat)
        #expect(request.url == stream.url)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-protobuf")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == InnerTubeClients.IOSProducer.userAgent)
    }
}

@Suite("SABR answers")
struct SABRAnswerTests {
    private let second = SABRStream.Piece.segment(SABRStream.Segment(number: 2, startMs: 6840, durationMs: 3320))
    private let secondSegmentHeader = "1414080148026a0c08bd05108180f9c0c1c482037006"
    private let videoFileHeader = "1414080040016a0c08bd05108180f9c0c1c482037004"
    private let firstAudioHeader = "141a080248016a12088c01108280f9c0c1c482031a044367634b7003"
    private let secondSegmentMedia = "150701a1a2a3a4a5a6"
    private let secondSegmentEnd = "160101"
    private let segment: [SABRAnswer.Media] = [
        .begins(length: 6), .bytes(Data([0xA1, 0xA2, 0xA3, 0xA4, 0xA5, 0xA6])), .ends,
    ]

    private func media(_ hex: String, of piece: SABRStream.Piece? = nil) -> [SABRAnswer.Media] {
        var answer = SABRAnswer(to: piece ?? second, of: videoFormat)
        return answer.media(in: bytes(hex))
    }

    @Test("passes a segment's bytes on, but not those of other files between them")
    func interleaved() {
        let answer = firstAudioHeader + secondSegmentHeader + "150401a1a2a3150402b1b2b3150401a4a5a6160102160101"
        #expect(
            media(answer) == [
                .begins(length: 6), .bytes(Data([0xA1, 0xA2, 0xA3])), .bytes(Data([0xA4, 0xA5, 0xA6])), .ends,
            ])
    }

    @Test("reads an answer that arrives byte by byte")
    func arrivesInPieces() {
        var answer = SABRAnswer(to: second, of: videoFormat)
        let data = bytes(secondSegmentHeader + secondSegmentMedia + secondSegmentEnd)
        #expect(data.flatMap { answer.media(in: Data([$0])) } == segment)
    }

    @Test("tells a file's header from its segments")
    func fileHeader() {
        let both =
            videoFileHeader + "15050001020304160100" + secondSegmentHeader + secondSegmentMedia + secondSegmentEnd
        #expect(media(both, of: .header) == [.begins(length: 4), .bytes(Data([1, 2, 3, 4])), .ends])
        #expect(media(both) == segment)
    }

    @Test("a segment shorter than announced doesn't end")
    func incomplete() {
        let media = media(secondSegmentHeader + "150401a1a2a3" + secondSegmentEnd)
        #expect(media == [.begins(length: 6), .bytes(Data([0xA1, 0xA2, 0xA3]))])
    }

    @Test("media counts even while an attestation is asked for")
    func mediaWithStatus() {
        #expect(media("3a020803" + secondSegmentHeader + secondSegmentMedia + secondSegmentEnd) == segment)
    }

    @Test(
        "says early that an attestation will be needed",
        arguments: [("3a020801", false), ("3a020802", true), ("3a020803", true), ("230320d00f", false)])
    func asksForAttestation(hex: String, expected: Bool) {
        var answer = SABRAnswer(to: second, of: videoFormat)
        _ = answer.media(in: bytes(hex))
        #expect(answer.asksForAttestation == expected)
    }

    private static let refusals: [(hex: String, expected: SABRAnswer.Refusal)] = [
        ("230320d00f", .retry(afterMs: 2000)),
        ("3a020803230320d00f", .attestationRequired),
        ("2c180a16736162722e6e6f5f766964656f5f73656c6563746564", .refused("sabr.no_video_selected")),
        (
            "2b1b0a1968747470733a2f2f6578616d706c652e636f6d2f6f74686572",
            .movedTo(URL(string: "https://example.com/other")!)
        ),
        ("2e00", .streamEnded),
        ("", .unexplained),
    ]

    @Test("says why there is no media", arguments: refusals)
    func refusal(hex: String, expected: SABRAnswer.Refusal) {
        var answer = SABRAnswer(to: second, of: videoFormat)
        #expect(answer.media(in: bytes(hex)).isEmpty)
        #expect(answer.refusal == expected)
    }
}

@Suite("UMP framing")
struct UMPReaderTests {
    private static let examples: [(hex: String, value: Int)] = [
        ("7f", 127), ("8002", 128), ("bfff", 16_383), ("c00002", 16_384), ("dfffff", 2_097_151),
        ("e0000002", 2_097_152), ("efffffff", 268_435_455), ("f000000010", 268_435_456),
        ("f0ffffffff", 4_294_967_295),
    ]

    @Test("reads numbers of one to five bytes", arguments: examples)
    func numbers(hex: String, value: Int) {
        var data = bytes(hex)
        #expect(UMPReader.popInteger(&data) == value)
        #expect(data.isEmpty)
    }

    @Test("keeps a part's start until its end arrives")
    func partInPieces() {
        var reader = UMPReader()
        #expect(reader.parts(in: bytes("1503aa")).isEmpty)
        #expect(
            reader.parts(in: bytes("bbcc1501dd15")) == [
                UMPReader.Part(type: 21, payload: bytes("aabbcc")), UMPReader.Part(type: 21, payload: bytes("dd")),
            ])
    }
}

@Suite("SABR streams of a player answer")
struct SABRPlayerAnswerTests {
    private func answer(format: [String: Any]) -> PlayerAnswer {
        PlayerAnswer([
            "streamingData": ["serverAbrStreamingUrl": "https://example.com/abr", "adaptiveFormats": [format]],
            "playerConfig": [
                "mediaCommonConfig": ["mediaUstreamerRequestConfig": ["videoPlaybackUstreamerConfig": "-_8="]]
            ],
        ])
    }

    @Test("reads the address, the configuration and the formats")
    func reads() throws {
        let stream = try #require(
            answer(format: [
                "itag": 140, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"", "lastModified": "1700000000000002",
                "xtags": "CgcK",
            ]).sabrStream(for: .iOSGoogleApp))
        #expect(stream.url.absoluteString == "https://example.com/abr")
        #expect(stream.configuration == Data([0xFB, 0xFF]))
        #expect(stream.formats.map(\.id) == [audioFormat.id])
    }

    private static let onlySABR = """
        {"playabilityStatus": {"status": "OK"}, "videoDetails": {"title": "A video"},
         "streamingData": {
           "serverAbrStreamingUrl": "https://example.com/abr", "hlsManifestUrl": "https://example.com/hls",
           "adaptiveFormats": [
             {"itag": 137, "mimeType": "video/mp4; codecs=\\"avc1.640028\\"", "height": 1080, "fps": 24,
              "qualityLabel": "1080p", "lastModified": "1700000000000001", "contentLength": "5000000000"},
             {"itag": 140, "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"", "lastModified": "1700000000000002"}]},
         "playerConfig": {"mediaCommonConfig": {"mediaUstreamerRequestConfig": {"videoPlaybackUstreamerConfig": "AA"}}}}
        """

    @Test("an answer asked for its SABR stream offers the files without addresses, and its HLS stream")
    func sabrInfo() async throws {
        let api = answeringAPI(ResponseJournal(folder: nil), answer: Self.onlySABR)
        let info = try await api.fetchSABRInfo(videoId: "v", client: .iOSGoogleApp)
        #expect(info.video.title == "A video")
        #expect(info.hlsURL?.absoluteString == "https://example.com/hls")
        #expect(info.sabr?.formats.first?.length == 5_000_000_000)
        #expect(
            info.h264VideoLadder(maximumHeight: nil).map(\.id) == info.sabr?.formats.prefix(1).map(\.description.id))
        #expect(info.bestAdaptiveAudioFormat != nil)
        #expect(try await api.fetchPlayerInfo(videoId: "v", client: .iOSGoogleApp).sabr == nil)
    }

    @Test("the answer for the backup keeps the files with addresses, the one that plays has no HLS stream")
    func partsOfAnAnswer() async throws {
        let api = answeringAPI(ResponseJournal(folder: nil), answer: Self.onlySABR)
        let info = try await api.fetchSABRInfo(videoId: "v", client: .iOSGoogleApp)
        #expect(info.withoutSABR.sabr == nil)
        #expect(info.withoutSABR.formats.isEmpty)
        #expect(info.withoutSABR.hlsURL == info.hlsURL)
        #expect(info.onlySABR.hlsURL == nil)
        #expect(info.onlySABR.formats == info.formats)
    }

    @Test("a live video's answer without a stream is no error, as its other stream plays")
    func liveInfo() async throws {
        let live = #"""
            {"playabilityStatus": {"status": "OK"}, "videoDetails": {"title": "Live", "isLive": true},
             "streamingData": {"hlsManifestUrl": "https://example.com/hls"}}
            """#
        let info = try await answeringAPI(ResponseJournal(folder: nil), answer: live)
            .fetchSABRInfo(videoId: "v", client: .iOSGoogleApp)
        #expect(info.sabr == nil && info.isLiveNow)
    }

    @Test("a prefetch gets the answer the player asks for first")
    func prefetched() async {
        let cache = scratchPreloadCache()
        await cache.configure(api: answeringAPI(ResponseJournal(folder: nil), answer: Self.onlySABR))
        await cache.prefetch(
            videoId: "v", sponsorCategories: [], authToken: nil, deArrowEnabled: false, priority: .immediate)
        await cache.prefetchTask(for: "v")?.value
        #expect(await cache.consume(videoId: "v").playerInfo?.sabr != nil)
    }

    @Test("the TV sign-in's answer has the stream too, for the version that asked")
    func sabrInfoWithTVSignIn() async throws {
        let api = answeringAPI(ResponseJournal(folder: nil), answer: Self.onlySABR)
        await api.setAuthToken("tv-token")
        let client = PlayerClient.tvSamsungSABR(version: "8.1", signatureTimestamp: 1)
        let stream = try #require(try await api.fetchSABRInfo(videoId: "v", client: client).sabr)
        #expect(stream.client.nameID == 7)
        #expect(stream.client.text("clientVersion") == "8.1")
    }

    @Test("the TV app's version comes from YouTube's TV page; a page without one is an error")
    func tvAppVersion() async throws {
        let page = #"<script>ytcfg.set({"INNERTUBE_CLIENT_VERSION":"7.20261220.19.00"})</script>"#
        let api = answeringAPI(ResponseJournal(folder: nil), answer: page)
        #expect(try await api.fetchTVAppVersion() == "7.20261220.19.00")
        let consent = answeringAPI(ResponseJournal(folder: nil), answer: "<html>Before you continue</html>")
        await #expect(throws: URLError.self) { try await consent.fetchTVAppVersion() }
    }

    @Test("a client without such a stream is an error, so that the next one is asked")
    func noSABRInfo() async {
        let api = answeringAPI(ResponseJournal(folder: nil), answer: Self.onlySABR)
        await #expect(throws: APIError.self) { try await api.fetchSABRInfo(videoId: "v", client: .androidVR) }
    }

    @Test("has none for files without a date, unless the video is live")
    func live() {
        #expect(answer(format: ["itag": 140, "mimeType": "audio/mp4"]).sabrStream(for: .iOSGoogleApp) == nil)
    }
}
