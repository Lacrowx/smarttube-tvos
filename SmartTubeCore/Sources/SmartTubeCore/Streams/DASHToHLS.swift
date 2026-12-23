import Foundation

// MARK: - DASH → HLS
//
// YouTube's adaptive formats are fragmented MP4 files: `ftyp` + `moov` (init), a `sidx`
// index listing every fragment's byte size and duration, then `moof`/`mdat` fragments.
// AVURLAsset opens these slowly (it walks the fragments) and the CDN throttles single
// requests over ~10 MB, but AVPlayer plays them well as HLS: an `EXT-X-MAP` byte range
// for the init section plus one `EXT-X-BYTERANGE` segment per `sidx` entry, all pointing
// at the original googlevideo URL. Used for the tvOS "4K via AV1" opt-in.

/// Byte layout of one fragmented-MP4 adaptive file, parsed from its first bytes.
public struct DASHSegmentIndex: Equatable, Sendable {
    public struct Segment: Equatable, Sendable {
        public let offset: Int64
        public let length: Int64
        public let duration: Double
    }

    /// Length of `ftyp` + `moov`, i.e. the HLS `EXT-X-MAP` byte range `initLength@0`.
    public let initLength: Int64
    public let segments: [Segment]
    /// The exact frame rate of a video file, e.g. 24000/1001; nil when its first fragment doesn't say.
    public var frameRate: Double?

    /// Peak segment bitrate in bits per second (HLS `BANDWIDTH`), see `DASHToHLS.peakBitrate`.
    public var peakBitrate: Int {
        DASHToHLS.peakBitrate(
            segments: segments.map { (bytes: $0.length, seconds: $0.duration) },
            targetDuration: DASHToHLS.targetDuration(segments.map(\.duration)))
    }

    /// Average bitrate in bits per second (HLS `AVERAGE-BANDWIDTH`).
    public var averageBitrate: Int {
        let seconds = segments.reduce(0) { $0 + $1.duration }
        let bytes = segments.reduce(Int64(0)) { $0 + $1.length }
        return seconds > 0 ? DASHToHLS.bitrate(Double(bytes) * 8 / seconds) : 0
    }

    /// Parses top-level boxes from the start of the file until the `sidx` box.
    /// Returns `nil` when `moov` or a complete `sidx` is not inside `data`.
    public static func parse(_ data: Data) -> DASHSegmentIndex? {
        let bytes = [UInt8](data)
        var offset = 0
        var initLength: Int64?
        while offset + 8 <= bytes.count {
            var size = Int(bytes.u32(at: offset))
            let type = String(bytes: bytes[offset + 4..<offset + 8], encoding: .ascii) ?? ""
            var headerLength = 8
            if size == 1 {
                guard offset + 16 <= bytes.count, let largeSize = Int(exactly: bytes.u64(at: offset + 8)) else {
                    return nil
                }
                size = largeSize
                headerLength = 16
            }
            let (boxEnd, overflow) = offset.addingReportingOverflow(size)
            guard size >= headerLength, !overflow else { return nil }
            switch type {
            case "moov":
                initLength = Int64(boxEnd)
            case "sidx":
                guard let initLength, boxEnd <= bytes.count else { return nil }
                var index = parseSidx(bytes, body: offset + headerLength, boxEnd: boxEnd, initLength: initLength)
                index?.frameRate = frameRate(bytes)
                return index
            case "moof", "mdat":
                return nil
            default:
                break
            }
            offset = boxEnd
        }
        return nil
    }

    /// Reads a `sidx` box whose body starts at `body` and which ends at `boxEnd` (within `bytes`).
    /// Returns nil for a box too small for its fields or entries, or offsets past `Int64`.
    private static func parseSidx(_ bytes: [UInt8], body: Int, boxEnd: Int, initLength: Int64) -> DASHSegmentIndex? {
        // version/flags, reference ID, timescale, then 32- or 64-bit times, reserved, count.
        guard body < boxEnd else { return nil }
        let version = bytes[body]
        guard body + (version == 0 ? 24 : 32) <= boxEnd else { return nil }
        let timescale = Double(bytes.u32(at: body + 8))
        guard timescale > 0 else { return nil }
        var cursor = body + 12
        let firstOffset: Int64
        if version == 0 {
            firstOffset = Int64(bytes.u32(at: cursor + 4))
            cursor += 8
        } else {
            guard let offset = Int64(exactly: bytes.u64(at: cursor + 8)) else { return nil }
            firstOffset = offset
            cursor += 16
        }
        let count = Int(UInt16(bytes[cursor + 2]) << 8 | UInt16(bytes[cursor + 3]))
        cursor += 4
        guard cursor + count * 12 <= boxEnd else { return nil }
        var segments: [Segment] = []
        segments.reserveCapacity(count)
        var (position, overflow) = Int64(boxEnd).addingReportingOverflow(firstOffset)
        for _ in 0..<count where !overflow {
            let length = Int64(bytes.u32(at: cursor) & 0x7FFF_FFFF)
            let duration = Double(bytes.u32(at: cursor + 4)) / timescale
            segments.append(Segment(offset: position, length: length, duration: duration))
            (position, overflow) = position.addingReportingOverflow(length)
            cursor += 12
        }
        return segments.isEmpty || overflow ? nil : DASHSegmentIndex(initLength: initLength, segments: segments)
    }

    /// The track's timescale over the frames' duration in the first fragment.
    private static func frameRate(_ bytes: [UInt8]) -> Double? {
        guard let header = body(of: ["moov", "trak", "mdia", "mdhd"], in: bytes),
            let fragment = body(of: ["moof", "traf", "tfhd"], in: bytes)
        else { return nil }
        // version/flags, then the creation and modification times (64-bit in version 1).
        let timescaleOffset = header.lowerBound + (bytes[header.lowerBound] == 0 ? 12 : 20)
        // flags, track ID, then the optional base offset and sample description before the duration.
        let flags = bytes.u32(at: fragment.lowerBound)
        let durationOffset = fragment.lowerBound + 8 + (flags & 0x1 != 0 ? 8 : 0) + (flags & 0x2 != 0 ? 4 : 0)
        guard flags & 0x8 != 0, timescaleOffset + 4 <= header.upperBound, durationOffset + 4 <= fragment.upperBound
        else { return nil }
        let duration = bytes.u32(at: durationOffset)
        return duration > 0 ? Double(bytes.u32(at: timescaleOffset)) / Double(duration) : nil
    }

    /// The contents of the first box at `path` (at least 4 bytes), when all of it is in `bytes`.
    private static func body(of path: [String], in bytes: [UInt8]) -> Range<Int>? {
        var range = bytes.startIndex..<bytes.endIndex
        for type in path {
            var offset = range.lowerBound
            while true {
                guard offset + 12 <= range.upperBound else { return nil }
                let size = Int(bytes.u32(at: offset))
                guard size >= 12, offset + size <= range.upperBound else { return nil }
                if bytes[offset + 4..<offset + 8].elementsEqual(type.utf8) {
                    range = offset + 8..<offset + size
                    break
                }
                offset += size
            }
        }
        return range
    }
}

/// Builds HLS playlists over byte ranges of DASH files.
public enum DASHToHLS {
    public struct Variant: Sendable {
        public let uri: String
        public let codecs: String
        public let width: Int
        public let height: Int
        public let frameRate: Double
        public let peakBitrate: Int
        public let averageBitrate: Int
        /// HLS `VIDEO-RANGE` (`SDR`, `PQ`, `HLG`); derived from `codecs` by default.
        public let videoRange: String

        public init(
            uri: String, codecs: String, width: Int, height: Int, frameRate: Double, peakBitrate: Int,
            averageBitrate: Int, videoRange: String? = nil
        ) {
            self.uri = uri
            self.codecs = codecs
            self.width = width
            self.height = height
            self.frameRate = frameRate
            self.peakBitrate = peakBitrate
            self.averageBitrate = averageBitrate
            self.videoRange = videoRange ?? DASHToHLS.videoRange(fromCodecs: codecs)
        }
    }

    /// HLS `VIDEO-RANGE` from an AV1/VP9 codec string's transfer characteristics:
    /// `av01.P.LLT.DD.M.CCC.cp.tc.mc.F` / `vp09.PP.LL.DD.CC.cp.tc.mc.FF` (`tc` 16 = PQ, 18 = HLG).
    /// Short forms such as `av01.0.12M.08` carry no colour info and are SDR.
    public static func videoRange(fromCodecs codecs: String) -> String {
        let parts = codecs.split(separator: ".").map(String.init)
        let transferIndex: Int
        switch parts.first {
        case "av01": transferIndex = 7
        case "vp09": transferIndex = 6
        default: return "SDR"
        }
        guard parts.count > transferIndex else { return "SDR" }
        switch Int(parts[transferIndex]) {
        case 16: return "PQ"
        case 18: return "HLG"
        default: return "SDR"
        }
    }

    /// The frame rate to declare for a file: YouTube's answer only has a whole number, and a TV
    /// switched to 24 Hz for a 23.976 fps video repeats a frame every 42 seconds. `exact`, from the
    /// file, counts only near that number.
    public static func frameRate(declared: Int, exact: Double?) -> Double {
        exact.flatMap { abs($0 - Double(declared)) < 0.5 ? $0 : nil } ?? Double(declared)
    }

    /// The same where the file's fragments aren't there yet: each of its segments has a whole number of frames.
    public static func frameRate(declared: Int, segmentDurations: [Double]) -> Double {
        func distanceFromWholeFrames(at rate: Double) -> Double {
            segmentDurations.reduce(0) { $0 + abs($1 * rate - ($1 * rate).rounded()) }
        }
        let rate = Double(declared)
        let broadcastRate = rate * 1000 / 1001
        return distanceFromWholeFrames(at: broadcastRate) < distanceFromWholeFrames(at: rate) ? broadcastRate : rate
    }

    /// HLS `FRAME-RATE`: at most three decimals, none for a whole number.
    public static func frameRateText(_ frameRate: Double) -> String {
        frameRate == frameRate.rounded() ? String(Int(frameRate)) : String(format: "%.3f", frameRate)
    }

    /// HLS `EXT-X-TARGETDURATION` for segments of these durations: the longest, rounded up,
    /// at least 1 (an index of zero durations would divide by zero in `peakBitrate`).
    public static func targetDuration(_ durations: [Double]) -> Int {
        max(1, Int((durations.max() ?? 1).rounded(.up)))
    }

    /// HLS peak segment bitrate (RFC 8216, 4.3.4.2): the highest rate over any run of
    /// consecutive segments lasting 0.5 to 1.5 times the target duration, so one very short
    /// fragment cannot inflate it. Falls back to the overall rate when no run qualifies.
    public static func peakBitrate(segments: [(bytes: Int64, seconds: Double)], targetDuration: Int) -> Int {
        let shortest = Double(targetDuration) * 0.5
        let longest = Double(targetDuration) * 1.5
        var peak: Double?
        for start in segments.indices {
            var bytes: Int64 = 0
            var seconds = 0.0
            for segment in segments[start...] {
                bytes += segment.bytes
                seconds += segment.seconds
                if seconds > longest { break }
                if seconds >= shortest { peak = max(peak ?? 0, Double(bytes) * 8 / seconds) }
            }
        }
        if let peak { return bitrate(peak) }
        let totalSeconds = segments.reduce(0) { $0 + $1.seconds }
        let totalBytes = segments.reduce(Int64(0)) { $0 + $1.bytes }
        return totalSeconds > 0 ? bitrate(Double(totalBytes) * 8 / totalSeconds) : 0
    }

    /// `bitsPerSecond` as a whole number; 0 from 1 Pbit/s up (a corrupt index), which also
    /// keeps the playlists' bitrate sums from overflowing.
    static func bitrate(_ bitsPerSecond: Double) -> Int {
        bitsPerSecond.isFinite && bitsPerSecond < 1e15 ? Int(bitsPerSecond) : 0
    }

    /// VOD media playlist for one DASH file. A long video has thousands of fragments, each
    /// repeating the (long, signed) URL, so the text is built in one buffer.
    public static func mediaPlaylist(url: URL, index: DASHSegmentIndex) -> String {
        let target = targetDuration(index.segments.map(\.duration))
        let uri = url.absoluteString
        var text = """
            #EXTM3U
            #EXT-X-VERSION:7
            #EXT-X-TARGETDURATION:\(target)
            #EXT-X-PLAYLIST-TYPE:VOD
            #EXT-X-INDEPENDENT-SEGMENTS
            #EXT-X-MAP:URI="\(uri)",BYTERANGE="\(index.initLength)@0"

            """
        text.reserveCapacity(text.utf8.count + index.segments.count * (uri.utf8.count + 64) + 16)
        for segment in index.segments {
            text += "#EXTINF:"
            text += fixedPoint5(segment.duration)
            text += ",\n#EXT-X-BYTERANGE:"
            text += String(segment.length)
            text += "@"
            text += String(segment.offset)
            text += "\n"
            text += uri
            text += "\n"
        }
        text += "#EXT-X-ENDLIST\n"
        return text
    }

    /// `value` with five decimals, as `String(format: "%.5f")` writes it for a non-negative
    /// duration, without the cost of a format string per segment.
    static func fixedPoint5(_ value: Double) -> String {
        let scaled = Int64((value * 100_000).rounded())
        let fraction = String(scaled % 100_000)
        return String(scaled / 100_000) + "." + String(repeating: "0", count: 5 - fraction.count) + fraction
    }

    /// The video's sound in one language.
    public struct AudioRendition: Sendable {
        let uri: String
        let name: String
        let language: String?
        let isOriginal: Bool

        public init(uri: String, name: String = "Original", language: String? = nil, isOriginal: Bool = true) {
            self.uri = uri
            self.name = name
            self.language = language
            self.isOriginal = isOriginal
        }

        /// AVPlayer must not start with a dub because the system has its language: Settings says which one plays.
        fileprivate func tag(channels: Int?) -> String {
            let selection = isOriginal ? "DEFAULT=YES,AUTOSELECT=YES" : "DEFAULT=NO,AUTOSELECT=NO"
            return "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"\(name)\","
                + (language.map { "LANGUAGE=\"\($0)\"," } ?? "") + "\(selection),URI=\"\(uri)\""
                + (channels.map { ",CHANNELS=\"\($0)\"" } ?? "")
        }
    }

    /// `multivariantPlaylist` for a video whose sound is one file.
    public static func multivariantPlaylist(
        variants: [Variant], audioURI: String, audioCodec: String, audioPeakBitrate: Int, audioAverageBitrate: Int,
        audioChannels: Int? = nil, previews: Variant? = nil
    ) -> String {
        multivariantPlaylist(
            variants: variants, audio: [AudioRendition(uri: audioURI)], audioCodec: audioCodec,
            audioPeakBitrate: audioPeakBitrate, audioAverageBitrate: audioAverageBitrate,
            audioChannels: audioChannels, previews: previews)
    }

    /// Multivariant (master) playlist: video variants sharing the audio renditions, and the
    /// keyframe track for scrub previews (`ScrubPreviews`).
    /// `audioChannels` goes into the renditions' `CHANNELS`, which Apple's HLS authoring rules ask for.
    public static func multivariantPlaylist(
        variants: [Variant], audio: [AudioRendition], audioCodec: String, audioPeakBitrate: Int,
        audioAverageBitrate: Int, audioChannels: Int? = nil, previews: Variant? = nil
    ) -> String {
        var lines =
            ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-INDEPENDENT-SEGMENTS"]
            + audio.map { $0.tag(channels: audioChannels) }
        for variant in variants.sorted(by: { $0.height > $1.height }) {
            lines.append(
                "#EXT-X-STREAM-INF:BANDWIDTH=\(variant.peakBitrate + audioPeakBitrate),"
                    + "AVERAGE-BANDWIDTH=\(variant.averageBitrate + audioAverageBitrate),"
                    + "CODECS=\"\(variant.codecs),\(audioCodec)\",RESOLUTION=\(variant.width)x\(variant.height),"
                    + "FRAME-RATE=\(frameRateText(variant.frameRate)),VIDEO-RANGE=\(variant.videoRange),AUDIO=\"aud\"")
            lines.append(variant.uri)
        }
        if let previews {
            lines.append(
                "#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=\(previews.peakBitrate),CODECS=\"\(previews.codecs)\","
                    + "RESOLUTION=\(previews.width)x\(previews.height),URI=\"\(previews.uri)\"")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Extracts the `codecs="…"` value from a YouTube mimeType, e.g. `av01.0.12M.08`.
    public static func codecs(fromMimeType mimeType: String) -> String? {
        guard let start = mimeType.range(of: "codecs=\"") else { return nil }
        let rest = mimeType[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        let value = rest[..<end].trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }
}

extension [UInt8] {
    fileprivate func u32(at index: Int) -> UInt32 {
        UInt32(self[index]) << 24 | UInt32(self[index + 1]) << 16 | UInt32(self[index + 2]) << 8
            | UInt32(self[index + 3])
    }

    fileprivate func u64(at index: Int) -> UInt64 {
        UInt64(u32(at: index)) << 32 | UInt64(u32(at: index + 4))
    }
}
