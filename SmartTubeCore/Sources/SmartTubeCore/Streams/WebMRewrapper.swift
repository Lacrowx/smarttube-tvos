import Foundation

/// Turns one segment of a WebM file into MP4 fragments while it arrives: AVPlayer can't read WebM, measures the
/// connection by the pace of the bytes, and gives up on a segment that sends none for some seconds.
public struct WebMRewrapper {
    static let framesPerFragment = 4
    /// What MP4 needs more than WebM: up to 40 bytes for each of 120 frames.
    private static let extraBytesPerSecond = 40 * 120
    /// The boxes of the first and last fragment and the `free` box's own header.
    private static let extraBytes = 256

    /// Bytes of the whole MP4 segment, known before it arrives: AVPlayer picks a quality above the connection's speed
    /// when it isn't told. A `free` box fills what the frames leave.
    public static func length(of segment: WebMIndex.Segment, bytes: Int) -> Int {
        bytes + extraBytes + Int(segment.durationSeconds * Double(extraBytesPerSecond))
    }

    private let number: Int
    private let endMs: Int64
    private let frameDurationMs: Double?
    private var remaining: Int
    private var reader: WebMFrameReader
    private var frames: [WebMFrame] = []
    private var fragmentCount = 0
    /// How much of the first frame's data is out already, once its fragment has begun.
    private var firstFrameBytes: Int?

    /// - Parameters:
    ///   - number: the segment's place in `index.segments`.
    ///   - length: see `length(of:bytes:)`.
    public init(_ segment: WebMIndex.Segment, number: Int, of index: WebMIndex, length: Int) {
        self.number = number
        endMs = segment.endMs
        frameDurationMs = index.frameRate.map { 1000 / $0 }
        remaining = length
        reader = WebMFrameReader(timecodeScale: index.timecodeScale)
    }

    /// What can be passed on once `data`, the segment's next bytes, is there; empty when that is nothing.
    public mutating func fragments(from data: Data) -> Data {
        frames += reader.frames(in: data)
        var fragments = firstFrame()
        // A frame lasts until the next one, so a fragment waits for the frame after it.
        while frames.count > Self.framesPerFragment {
            let next = frames[Self.framesPerFragment]
            fragments += fragment(of: Array(frames.prefix(Self.framesPerFragment)), endMs: next.timeMs)
            frames.removeFirst(Self.framesPerFragment)
        }
        remaining -= fragments.count
        return fragments
    }

    /// What is left once the segment is complete; nil when it had no frames or they don't fit its length.
    public mutating func lastFragment() -> Data? {
        let last = fragment(of: frames, endMs: endMs)
        frames = []
        remaining -= last.count
        guard fragmentCount > 0, remaining >= Self.boxHeaderLength else { return nil }
        return last + Data(FragmentedMP4.box("free", [UInt8](repeating: 0, count: remaining - Self.boxHeaderLength)))
    }
    private static let boxHeaderLength = 8

    private mutating func fragment(of frames: [WebMFrame], endMs: Int64) -> Data {
        guard !frames.isEmpty else { return Data() }
        return Data(FragmentedMP4.mediaSegment(sequence: nextSequence(), frames: frames, endMs: endMs))
    }

    private mutating func nextSequence() -> UInt32 {
        fragmentCount += 1
        return UInt32(clamping: number * 1000 + fragmentCount)
    }

    /// The next bytes of the segment's first frame, a fragment of its own that begins before the frame is complete: a
    /// key frame in 4K can take a slow connection longer than AVPlayer waits.
    private mutating func firstFrame() -> Data {
        guard let frameDurationMs else { return Data() }
        var bytes = Data()
        if fragmentCount == 0, let first = frames.first?.sample ?? reader.unfinishedFrame?.sample {
            let endMs = first.timeMs + Int64(frameDurationMs.rounded())
            bytes += FragmentedMP4.mediaSegmentStart(sequence: nextSequence(), samples: [first], endMs: endMs)
            firstFrameBytes = 0
        }
        guard let sent = firstFrameBytes else { return bytes }
        if let first = frames.first {
            bytes += first.data.dropFirst(sent)
            frames.removeFirst()
            firstFrameBytes = nil
        } else if let arrived = reader.unfinishedFrame?.data {
            bytes += arrived.dropFirst(sent)
            firstFrameBytes = arrived.count
        }
        return bytes
    }
}

/// A video frame from a WebM cluster (a VP9 superframe counts as one frame).
public struct WebMFrame: Sendable {
    public let timeMs: Int64
    public let isKey: Bool
    public let data: ArraySlice<UInt8>

    var sample: FragmentedMP4.Sample { FragmentedMP4.Sample(timeMs: timeMs, isKey: isKey, size: data.count) }
}

/// Reads the frames of a WebM file's clusters from pieces of any size.
struct WebMFrameReader {
    private enum ElementID {
        static let cluster: UInt32 = 0x1F43_B675
        static let clusterTime: UInt32 = 0xE7
        static let simpleBlock: UInt32 = 0xA3
        static let blockGroup: UInt32 = 0xA0
        static let block: UInt32 = 0xA1
        static let referenceBlock: UInt32 = 0xFB
    }

    let timecodeScale: UInt64
    private var unread: [UInt8] = []
    private var clusterTime: Int64 = 0

    init(timecodeScale: UInt64) { self.timecodeScale = timecodeScale }

    /// The frames that `data`, the next bytes, completes. The first bytes must start a cluster.
    mutating func frames(in data: Data) -> [WebMFrame] {
        unread += data
        var frames: [WebMFrame] = []
        var position = 0
        while let element = EBMLElement.read(unread, at: position), let end = element.end {
            if element.id == ElementID.cluster {
                position = element.dataStart
                continue
            }
            guard end <= unread.count else { break }
            if let frame = frame(in: element) { frames.append(frame) }
            position = end
        }
        // A new array: the frames are slices of the old one.
        if position > 0 { unread = Array(unread[position...]) }
        return frames
    }

    /// The frame the unread bytes end in: what it will be, and its data so far.
    var unfinishedFrame: (sample: FragmentedMP4.Sample, data: ArraySlice<UInt8>)? {
        guard let element = EBMLElement.read(unread, at: 0), element.id == ElementID.simpleBlock, let end = element.end,
            let start = blockStart(element, isKey: nil)
        else { return nil }
        let sample = FragmentedMP4.Sample(timeMs: start.timeMs, isKey: start.isKey, size: end - start.dataStart)
        return (sample, unread[start.dataStart...])
    }

    private mutating func frame(in element: EBMLElement) -> WebMFrame? {
        switch element.id {
        case ElementID.clusterTime:
            clusterTime = Int64(clamping: element.unsigned(unread))
            return nil
        case ElementID.simpleBlock:
            return block(element, isKey: nil)
        case ElementID.blockGroup:
            let parts = element.children(unread)
            let isKey = !parts.contains { $0.id == ElementID.referenceBlock }
            return parts.first { $0.id == ElementID.block }.flatMap { block($0, isKey: isKey) }
        default:
            return nil
        }
    }

    private func block(_ element: EBMLElement, isKey: Bool?) -> WebMFrame? {
        guard let end = element.end, end <= unread.count, let start = blockStart(element, isKey: isKey) else {
            return nil
        }
        return WebMFrame(timeMs: start.timeMs, isKey: start.isKey, data: unread[start.dataStart..<end])
    }

    private struct BlockStart {
        let timeMs: Int64
        let isKey: Bool
        let dataStart: Int
    }

    /// What comes before a block's data; nil until it is there.
    /// - Parameter isKey: nil when the block says so itself.
    private func blockStart(_ element: EBMLElement, isKey: Bool?) -> BlockStart? {
        let limit = min(element.end ?? 0, unread.count)
        guard element.dataStart < limit else { return nil }
        let trackLength = unread[element.dataStart].leadingZeroBitCount + 1
        let header = element.dataStart + trackLength
        guard trackLength <= 8, header + 3 <= limit else { return nil }
        let relative = Int16(bitPattern: UInt16(unread[header]) << 8 | UInt16(unread[header + 1]))
        let flags = unread[header + 2]
        guard flags & 0x06 == 0 else { return nil }  // laced blocks don't occur in YouTube video
        let (ticks, addOverflow) = clusterTime.addingReportingOverflow(Int64(relative))
        let (scaled, multiplyOverflow) = ticks.multipliedReportingOverflow(by: Int64(clamping: timecodeScale))
        guard !addOverflow, !multiplyOverflow else { return nil }
        return BlockStart(timeMs: scaled / 1_000_000, isKey: isKey ?? (flags & 0x80 != 0), dataStart: header + 3)
    }
}
