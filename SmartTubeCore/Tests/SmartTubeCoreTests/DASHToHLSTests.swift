import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - DASHToHLSTests
//
// The tvOS "4K via AV1" path turns a YouTube DASH file's `sidx` index into an HLS playlist
// of byte ranges. Fixture layout mirrors a real file: ftyp, moov, sidx, then moof.

@Suite("DASH → HLS")
struct DASHToHLSTests {

    private func box(_ type: String, _ body: [UInt8]) -> [UInt8] {
        be32(UInt32(8 + body.count)) + Array(type.utf8) + body
    }

    private func be32(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    }
    private func be64(_ value: UInt64) -> [UInt8] { be32(UInt32(value >> 32)) + be32(UInt32(value & 0xFFFF_FFFF)) }

    /// sidx with `refs` = [(size, duration)] at `timescale`.
    private func sidx(version: UInt8, timescale: UInt32, firstOffset: UInt32, refs: [(UInt32, UInt32)]) -> [UInt8] {
        var body: [UInt8] = [version, 0, 0, 0] + be32(1) + be32(timescale)
        body += version == 0 ? be32(0) + be32(firstOffset) : be64(0) + be64(UInt64(firstOffset))
        body += [0, 0, UInt8(refs.count >> 8), UInt8(refs.count & 0xFF)]
        for (size, duration) in refs { body += be32(size) + be32(duration) + be32(0x9000_0000) }
        return box("sidx", body)
    }

    private struct SampleFile {
        let data: Data
        let initLength: Int
        let sidxEnd: Int
    }

    private func file(version: UInt8 = 0, firstOffset: UInt32 = 0) -> SampleFile {
        let ftyp = box("ftyp", Array("dash".utf8) + be32(0))
        let moov = box("moov", [UInt8](repeating: 0, count: 40))
        let index = sidx(
            version: version, timescale: 1000, firstOffset: firstOffset,
            refs: [(1000, 5000), (2000, 5000), (500, 2500)])
        let bytes = ftyp + moov + index + box("moof", [])
        return SampleFile(
            data: Data(bytes), initLength: ftyp.count + moov.count, sidxEnd: ftyp.count + moov.count + index.count)
    }

    @Test("parses init length and contiguous segment byte ranges")
    func parsesIndex() throws {
        let sample = file()
        let data = sample.data
        let initLength = sample.initLength
        let sidxEnd = sample.sidxEnd
        let index = try #require(DASHSegmentIndex.parse(data))
        #expect(index.initLength == Int64(initLength))
        #expect(index.segments.map(\.offset) == [Int64(sidxEnd), Int64(sidxEnd + 1000), Int64(sidxEnd + 3000)])
        #expect(index.segments.map(\.length) == [1000, 2000, 500])
        #expect(index.segments.map(\.duration) == [5, 5, 2.5])
    }

    /// A video file whose frames last `frameDuration` at `timescale`, as YouTube writes it.
    private func video(timescale: UInt32, frameDuration: UInt32) -> Data {
        let mdhd = box("mdhd", be32(0) + be32(0) + be32(0) + be32(timescale) + be32(0) + be32(0))
        let tkhd = box("tkhd", be32(0))
        let moov = box("moov", box("mvhd", be32(0)) + box("trak", tkhd + box("mdia", mdhd)))
        let index = sidx(version: 0, timescale: timescale, firstOffset: 0, refs: [(1000, timescale)])
        // Flags: default-base-is-moof, default duration and sample description index.
        let tfhd = box("tfhd", be32(0x0002_000A) + be32(1) + be32(1) + be32(frameDuration))
        let moof = box("moof", box("mfhd", be32(0) + be32(1)) + box("traf", tfhd))
        return Data(box("ftyp", be32(0)) + moov + index + moof)
    }

    @Test(
        "the exact frame rate comes from the file",
        arguments: [(24000, 1001, "23.976"), (30000, 1001, "29.970"), (60000, 1001, "59.940"), (12800, 512, "25")])
    func frameRate(timescale: UInt32, frameDuration: UInt32, text: String) throws {
        let data = video(timescale: timescale, frameDuration: frameDuration)
        let rate = try #require(DASHSegmentIndex.parse(data)?.frameRate)
        #expect(DASHToHLS.frameRateText(rate) == text)
        // The index is complete without the first fragment, or with a part of it.
        #expect(DASHSegmentIndex.parse(data.dropLast(4))?.frameRate == nil)
        #expect(DASHSegmentIndex.parse(data.dropLast(4))?.segments.count == 1)
    }

    @Test("the declared frame rate stays when the file has none or quite another")
    func declaredFrameRate() {
        #expect(DASHToHLS.frameRate(declared: 24, exact: 23.976) == 23.976)
        #expect(DASHToHLS.frameRate(declared: 30, exact: nil) == 30)
        #expect(DASHToHLS.frameRate(declared: 30, exact: 1000) == 30)
    }

    @Test(
        "whole frames in the segments tell a broadcast rate from a round one",
        arguments: [
            (24, [5.005, 5.33867, 2.5025], "23.976"), (24, [5, 5.33333, 2.5], "24"), (25, [5, 5.12, 1.36], "25"),
            (30, [5.005, 4.97163, 1.001], "29.970"), (60, [10.01, 5.33867, 1.001], "59.940"), (60, [10, 5.35], "60"),
            (30, [], "30"),
        ])
    func frameRateOfSegments(declared: Int, seconds: [Double], text: String) {
        #expect(DASHToHLS.frameRateText(DASHToHLS.frameRate(declared: declared, segmentDurations: seconds)) == text)
    }

    @Test("honours sidx version 1 and first_offset")
    func parsesVersion1() throws {
        let sample = file(version: 1, firstOffset: 16)
        let data = sample.data
        let sidxEnd = sample.sidxEnd
        let index = try #require(DASHSegmentIndex.parse(data))
        #expect(index.segments.first?.offset == Int64(sidxEnd + 16))
    }

    @Test("returns nil when the sidx is cut off or missing")
    func rejectsIncomplete() {
        let sample = file()
        let data = sample.data
        let sidxEnd = sample.sidxEnd
        #expect(DASHSegmentIndex.parse(data.prefix(sidxEnd - 4)) == nil)
        let noSidx = Data(box("ftyp", []) + box("moov", []) + box("moof", []))
        #expect(DASHSegmentIndex.parse(noSidx) == nil)
    }

    @Test("bitrates come from segment sizes and durations")
    func bitrates() throws {
        let index = try #require(DASHSegmentIndex.parse(file().data))
        #expect(index.peakBitrate == 3200)  // 2000 B over 5 s
        #expect(index.averageBitrate == 2240)  // 3500 B × 8 over 12.5 s
    }

    @Test("a very short last fragment does not inflate the peak bitrate")
    func shortTrailingSegment() {
        let segments = [
            DASHSegmentIndex.Segment(offset: 0, length: 1_000_000, duration: 5),
            DASHSegmentIndex.Segment(offset: 1_000_000, length: 1_000_000, duration: 5),
            DASHSegmentIndex.Segment(offset: 2_000_000, length: 100_000, duration: 0.1),
        ]
        let index = DASHSegmentIndex(initLength: 100, segments: segments)
        // Alone the last fragment would be 8 Mbit/s; the HLS peak is taken over windows of at
        // least half the target duration, so it is 1.1 MB over 5.1 s.
        #expect(index.peakBitrate == Int(1_100_000.0 * 8 / 5.1))
    }

    @Test("peak over windows: no window long enough falls back to the overall rate")
    func peakWithoutQualifyingWindow() {
        #expect(DASHToHLS.peakBitrate(segments: [(bytes: 1000, seconds: 0.5)], targetDuration: 4) == 16000)
        #expect(DASHToHLS.peakBitrate(segments: [], targetDuration: 4) == 0)
    }

    @Test("zero durations and impossible rates give no bitrate instead of trapping")
    func corruptDurations() {
        let index = DASHSegmentIndex(
            initLength: 100,
            segments: [
                .init(offset: 100, length: 1000, duration: 0), .init(offset: 1100, length: 1000, duration: 0),
            ])
        #expect(DASHToHLS.targetDuration(index.segments.map(\.duration)) == 1)
        #expect(index.peakBitrate == 0)
        #expect(DASHToHLS.peakBitrate(segments: [(bytes: 4_000_000_000, seconds: 1e-9)], targetDuration: 1) == 0)
        #expect(
            DASHSegmentIndex(initLength: 0, segments: [.init(offset: 0, length: 1 << 40, duration: 1e-9)])
                .averageBitrate == 0)
    }

    @Test("media playlist maps init and every segment as byte ranges of the source URL")
    func mediaPlaylist() throws {
        let sample = file()
        let data = sample.data
        let initLength = sample.initLength
        let sidxEnd = sample.sidxEnd
        let index = try #require(DASHSegmentIndex.parse(data))
        let url = try #require(URL(string: "https://example.invalid/videoplayback?itag=401&a=b"))
        let text = DASHToHLS.mediaPlaylist(url: url, index: index)
        #expect(text.hasPrefix("#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:5\n"))
        #expect(text.contains("#EXT-X-MAP:URI=\"\(url.absoluteString)\",BYTERANGE=\"\(initLength)@0\""))
        #expect(text.contains("#EXTINF:5.00000,\n#EXT-X-BYTERANGE:1000@\(sidxEnd)\n\(url.absoluteString)"))
        #expect(text.contains("#EXT-X-BYTERANGE:500@\(sidxEnd + 3000)"))
        #expect(text.hasSuffix("#EXT-X-ENDLIST\n"))
    }

    @Test("segment durations are written as String(format: \"%.5f\") writes them")
    func fixedPoint5MatchesFormat() {
        for value in [0, 0.000004, 0.000005, 1.5, 4.99999, 4.999996, 5, 5.005, 10.123456, 123.45678] {
            #expect(DASHToHLS.fixedPoint5(value) == String(format: "%.5f", value), "\(value)")
        }
    }

    @Test("master playlist lists variants tallest first with combined bandwidth and audio group")
    func multivariantPlaylist() throws {
        let variants = [
            DASHToHLS.Variant(
                uri: "video1080.m3u8", codecs: "av01.0.09M.08", width: 1920, height: 1080, frameRate: 30,
                peakBitrate: 4_000_000, averageBitrate: 3_000_000),
            DASHToHLS.Variant(
                uri: "video2160.m3u8", codecs: "av01.0.12M.08", width: 3840, height: 2160, frameRate: 30,
                peakBitrate: 20_000_000, averageBitrate: 15_000_000),
        ]
        let text = DASHToHLS.multivariantPlaylist(
            variants: variants, audioURI: "audio.m3u8", audioCodec: "mp4a.40.2",
            audioPeakBitrate: 130_000, audioAverageBitrate: 128_000)
        #expect(
            text.contains("TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"Original\",DEFAULT=YES,AUTOSELECT=YES,URI=\"audio.m3u8\"")
        )
        let uhd = try #require(text.range(of: "RESOLUTION=3840x2160"))
        let fhd = try #require(text.range(of: "RESOLUTION=1920x1080"))
        #expect(uhd.lowerBound < fhd.lowerBound)
        #expect(text.contains("BANDWIDTH=20130000,AVERAGE-BANDWIDTH=15128000,CODECS=\"av01.0.12M.08,mp4a.40.2\""))
    }

    @Test("master playlist names the audio's channels when known")
    func multivariantPlaylistChannels() {
        let surround = DASHToHLS.multivariantPlaylist(
            variants: [], audioURI: "a.m3u8", audioCodec: "ec-3", audioPeakBitrate: 0, audioAverageBitrate: 0,
            audioChannels: 6)
        let unknown = DASHToHLS.multivariantPlaylist(
            variants: [], audioURI: "a.m3u8", audioCodec: "mp4a.40.2", audioPeakBitrate: 0, audioAverageBitrate: 0)

        #expect(surround.contains("AUTOSELECT=YES,URI=\"a.m3u8\",CHANNELS=\"6\"\n"))
        #expect(!unknown.contains("CHANNELS"))
    }

    @Test("master playlist lists the sound's languages; only the original can start by itself")
    func multivariantPlaylistLanguages() {
        let text = DASHToHLS.multivariantPlaylist(
            variants: [],
            audio: [
                .init(uri: "1.m3u8", name: "English", language: "en-US"),
                .init(uri: "2.m3u8", name: "Deutsch", language: "de", isOriginal: false),
            ], audioCodec: "mp4a.40.2", audioPeakBitrate: 0, audioAverageBitrate: 0)
        #expect(text.contains("NAME=\"English\",LANGUAGE=\"en-US\",DEFAULT=YES,AUTOSELECT=YES,URI=\"1.m3u8\"\n"))
        #expect(text.contains("NAME=\"Deutsch\",LANGUAGE=\"de\",DEFAULT=NO,AUTOSELECT=NO,URI=\"2.m3u8\"\n"))
    }

    @Test("a playlist of keyframes names its segments where the previews are loaded")
    func keyframesOnly() {
        let playlist =
            "#EXTM3U\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:5,\n0.m4s\n#EXT-X-ENDLIST"
        #expect(
            TrackServerPlaylists.keyframesOnly(playlist, segmentsAt: "p://x/3/")
                == "#EXTM3U\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-I-FRAMES-ONLY\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:5,\np://x/3/0.m4s\n#EXT-X-ENDLIST"
        )
    }

    @Test("master playlist lists the keyframe track for scrub previews")
    func multivariantPlaylistPreviews() {
        let previews = DASHToHLS.Variant(
            uri: "previews.m3u8", codecs: "avc1.4D4015", width: 426, height: 240, frameRate: 30,
            peakBitrate: 300_000, averageBitrate: 200_000)
        let text = DASHToHLS.multivariantPlaylist(
            variants: [], audioURI: "a.m3u8", audioCodec: "mp4a.40.2", audioPeakBitrate: 0, audioAverageBitrate: 0,
            previews: previews)
        #expect(
            text.contains(
                "#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=300000,CODECS=\"avc1.4D4015\",RESOLUTION=426x240,URI=\"previews.m3u8\""
            ))
    }

    @Test("VIDEO-RANGE comes from the codec string's transfer characteristics")
    func videoRangeFromCodecs() {
        #expect(DASHToHLS.videoRange(fromCodecs: "av01.0.13M.10.0.110.09.16.09.0") == "PQ")
        #expect(DASHToHLS.videoRange(fromCodecs: "av01.0.13M.10.0.110.09.18.09.0") == "HLG")
        #expect(DASHToHLS.videoRange(fromCodecs: "av01.0.12M.08") == "SDR")
        #expect(DASHToHLS.videoRange(fromCodecs: "vp09.02.51.10.01.09.16.09.00") == "PQ")
        #expect(DASHToHLS.videoRange(fromCodecs: "vp09.00.51.08") == "SDR")
        #expect(DASHToHLS.videoRange(fromCodecs: "avc1.640028") == "SDR")
    }

    @Test("master playlist marks HDR variants with VIDEO-RANGE=PQ")
    func multivariantPlaylistVideoRange() {
        let hdr = DASHToHLS.Variant(
            uri: "v.m3u8", codecs: "av01.0.13M.10.0.110.09.16.09.0", width: 3840, height: 2160, frameRate: 60,
            peakBitrate: 1, averageBitrate: 1)
        let sdr = DASHToHLS.Variant(
            uri: "s.m3u8", codecs: "av01.0.12M.08", width: 3840, height: 2160, frameRate: 30, peakBitrate: 1,
            averageBitrate: 1)
        let text = DASHToHLS.multivariantPlaylist(
            variants: [hdr, sdr], audioURI: "a.m3u8", audioCodec: "mp4a.40.2", audioPeakBitrate: 0,
            audioAverageBitrate: 0)
        #expect(text.contains("FRAME-RATE=60,VIDEO-RANGE=PQ,AUDIO=\"aud\"\nv.m3u8"))
        #expect(text.contains("FRAME-RATE=30,VIDEO-RANGE=SDR,AUDIO=\"aud\"\ns.m3u8"))
    }

    @Test("codecs are read from a YouTube mimeType")
    func codecsFromMime() {
        #expect(DASHToHLS.codecs(fromMimeType: #"video/mp4; codecs="av01.0.12M.08""#) == "av01.0.12M.08")
        #expect(DASHToHLS.codecs(fromMimeType: #"audio/mp4; codecs="mp4a.40.2""#) == "mp4a.40.2")
        #expect(DASHToHLS.codecs(fromMimeType: "video/mp4") == nil)
    }
}
