import Foundation

/// The segments of a live stream that can be watched now, and its playlist. They are known by when they start: the
/// numbers YouTube gives them don't always match how far it says the stream has got.
public struct LiveTimeline: Sendable {
    /// How far back the stream can be watched, as in YouTube's own HLS streams.
    static let windowMs = 60 * 60 * 1000

    private let segmentMs: Int
    private var firstNumber = 0
    private var starts: [Int]
    private var hasEnded = false

    public init(upTo head: SABRStream.LiveHead, segmentMs: Int) {
        self.segmentMs = segmentMs
        let earlier = max(0, min(Self.windowMs, head.startMs - head.earliestMs)) / segmentMs
        starts = (0...earlier).map { head.startMs - (earlier - $0) * segmentMs }
    }

    public mutating func advance(to head: SABRStream.LiveHead) {
        guard let last = starts.last else { return }
        hasEnded = head.isWhole && head.startMs == last
        guard head.startMs > last else { return }
        // An encoder that starts anew leaves a segment of another length.
        let new = max(1, Int((Double(head.startMs - last) / Double(segmentMs)).rounded()))
        starts += (1...new).map { last + (head.startMs - last) * $0 / new }
        let earliest = max(head.earliestMs, head.startMs - Self.windowMs)
        let expired = starts.prefix { $0 < earliest }.count
        starts.removeFirst(min(expired, starts.count - 1))
        firstNumber += expired
    }

    /// The segment the playlist calls `number`; nil when it isn't there any more.
    public func piece(_ number: Int) -> SABRStream.Piece? {
        let index = number - firstNumber
        // The middle, as a start could count as the segment before.
        return starts.indices.contains(index) ? .moment(ms: starts[index] + segmentMs / 2) : nil
    }

    public var newest: SABRStream.Piece { .moment(ms: (starts.last ?? 0) + segmentMs / 2) }

    /// The media playlist, the same for every track.
    public var playlist: String {
        let seconds = Double(segmentMs) / 1000
        var lines = [
            "#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(DASHToHLS.targetDuration([seconds]))",
            "#EXT-X-MEDIA-SEQUENCE:\(firstNumber)", "#EXT-X-INDEPENDENT-SEGMENTS", "#EXT-X-MAP:URI=\"init.mp4\"",
        ]
        for number in starts.indices {
            lines.append("#EXTINF:\(String(format: "%.5f", seconds)),")
            lines.append("\(firstNumber + number).m4s")
        }
        if hasEnded { lines.append("#EXT-X-ENDLIST") }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Takes the start of a live stream's MP4 segment apart. Each one begins with what other files have only once, before
/// their first segment.
public struct LiveSegmentStart {
    /// What describes the tracks; nil until all of it was there.
    public private(set) var initSegment: Data?
    private var start: [UInt8] = []

    public init() {}

    /// What `bytes`, the segment's next ones, have of its media.
    public mutating func media(in bytes: Data) -> Data {
        guard initSegment == nil else { return bytes }
        start += bytes
        var offset = 0
        while offset + 8 <= start.count {
            let size = start[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
            let isDescription = ["ftyp", "moov"].contains(
                String(bytes: start[offset + 4..<offset + 8], encoding: .ascii))
            guard isDescription, size >= 8 else {
                initSegment = Data(start[..<offset])
                return Data(start[offset...])
            }
            offset += size
        }
        return Data()
    }
}
