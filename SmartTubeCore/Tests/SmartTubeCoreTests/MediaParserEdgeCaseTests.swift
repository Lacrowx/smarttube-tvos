import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - MediaParserEdgeCaseTests
//
// The 4K parsers read bytes from the CDN. Corrupt or unexpected input must give nil or fewer
// frames, never a crash.

@Suite("Media parser edge cases")
struct MediaParserEdgeCaseTests {

    private func be32(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    }
    private func be64(_ value: UInt64) -> [UInt8] { be32(UInt32(value >> 32)) + be32(UInt32(value & 0xFFFF_FFFF)) }
    private func box(_ type: String, _ body: [UInt8]) -> [UInt8] {
        be32(UInt32(8 + body.count)) + Array(type.utf8) + body
    }
    private var initBoxes: [UInt8] { box("ftyp", Array("dash".utf8)) + box("moov", [0, 0, 0, 0]) }

    // MARK: sidx

    @Test func undersizedSidxIsRejected() {
        for bodyLength in [0, 4, 12, 20] {
            let data = Data(initBoxes + box("sidx", [UInt8](repeating: 0, count: bodyLength)) + box("moof", []))
            #expect(DASHSegmentIndex.parse(data) == nil, "sidx body of \(bodyLength) bytes")
        }
    }

    @Test func sidxCountingMoreEntriesThanItHoldsIsRejected() {
        let body: [UInt8] =
            [0, 0, 0, 0] + be32(1) + be32(1000) + be32(0) + be32(0) + [0, 0, 0, 5] + be32(100)
            + be32(1000) + be32(0)
        // The box ends before its five entries; trailing bytes after it must not be read as entries.
        let data = Data(initBoxes + box("sidx", body) + [UInt8](repeating: 0, count: 64))
        #expect(DASHSegmentIndex.parse(data) == nil)
    }

    @Test func zeroTimescaleIsRejected() {
        let body: [UInt8] =
            [0, 0, 0, 0] + be32(1) + be32(0) + be32(0) + be32(0) + [0, 0, 0, 1] + be32(100)
            + be32(1000) + be32(0)
        #expect(DASHSegmentIndex.parse(Data(initBoxes + box("sidx", body))) == nil)
    }

    @Test func hugeLargesizeDoesNotTrap() {
        let huge = be32(1) + Array("free".utf8) + be64(UInt64.max) + [0, 0, 0, 0]
        #expect(DASHSegmentIndex.parse(Data(initBoxes + huge)) == nil)
    }

    @Test func hugeFirstOffsetDoesNotTrap() {
        let body: [UInt8] =
            [1, 0, 0, 0] + be32(1) + be32(1000) + be64(0) + be64(UInt64.max) + [0, 0, 0, 1]
            + be32(100) + be32(1000) + be32(0)
        #expect(DASHSegmentIndex.parse(Data(initBoxes + box("sidx", body))) == nil)
    }

    // MARK: EBML

    @Test(
        arguments: [
            ([0xA3, 0x85], 5),
            ([0xA3, 0x40, 0x05], 5),
            ([0xA3, 0x20, 0x00, 0x05], 5),
            ([0xA3, 0x10, 0x00, 0x00, 0x05], 5),
        ] as [([UInt8], Int)])
    func ebmlSizesOfOneToFourBytes(header: [UInt8], size: Int) throws {
        let element = try #require(EBMLElement.read(header + [UInt8](repeating: 0, count: size), at: 0))
        #expect(element.id == 0xA3)
        #expect(element.size == size)
        #expect(element.dataStart == header.count)
    }

    @Test func allOnesSizeMeansUnknown() throws {
        #expect(try #require(EBMLElement.read([0xA3, 0xFF], at: 0)).size == nil)
        #expect(try #require(EBMLElement.read([0xA3, 0x7F, 0xFF], at: 0)).size == nil)
    }

    private func simpleBlock(_ data: [UInt8]) -> [UInt8] {
        [0xA3, 0x80 | UInt8(4 + data.count), 0x81, 0, 0, 0x80] + data
    }

    @Test func unknownSizeClusterGivesNoFramesInsteadOfTrapping() {
        let cluster: [UInt8] = [0x1F, 0x43, 0xB6, 0x75, 0xFF, 0xE7, 0x81, 0x00] + simpleBlock([1, 2])
        var reader = WebMFrameReader(timecodeScale: 1_000_000)
        #expect(reader.frames(in: Data(cluster)).isEmpty)
    }

    @Test func truncatedLastClusterKeepsTheEarlierFrames() {
        let content: [UInt8] = [0xE7, 0x81, 0x00] + simpleBlock([1, 2])
        let whole: [UInt8] = [0x1F, 0x43, 0xB6, 0x75, 0x80 | UInt8(content.count)] + content
        var reader = WebMFrameReader(timecodeScale: 1_000_000)
        let frames = reader.frames(in: Data(whole + whole.dropLast(2)))
        #expect(frames.map { Array($0.data) } == [[1, 2]])
    }

    @Test func outOfRangeNumbersDoNotTrap() {
        var reader = WebMFrameReader(timecodeScale: .max)
        // Cluster time and block offsets that overflow when scaled.
        let content: [UInt8] = [0xE7, 0x88] + [UInt8](repeating: 0xFF, count: 8) + simpleBlock([7])
        let cluster: [UInt8] = [0x1F, 0x43, 0xB6, 0x75, 0x80 | UInt8(content.count)] + content
        _ = reader.frames(in: Data(cluster))
    }

    @Test func oversizedHeaderNumbersDoNotTrap() {
        // Info with a TimecodeScale of 2^64-1 and a duration of 1e300.
        let scale: [UInt8] = [0x2A, 0xD7, 0xB1, 0x88] + [UInt8](repeating: 0xFF, count: 8)
        let durationBits = Double(1e300).bitPattern
        let duration: [UInt8] = [0x44, 0x89, 0x88] + (0..<8).map { UInt8(durationBits >> (56 - 8 * $0) & 0xFF) }
        let infoBody = scale + duration
        let info: [UInt8] = [0x15, 0x49, 0xA9, 0x66, 0x80 | UInt8(infoBody.count)] + infoBody
        let width: [UInt8] = [0xB0, 0x88] + [UInt8](repeating: 0xFF, count: 8)
        let video: [UInt8] = [0xE0, 0x80 | UInt8(width.count)] + width
        let entry: [UInt8] = [0xAE, 0x80 | UInt8(video.count)] + video
        let tracks: [UInt8] = [0x16, 0x54, 0xAE, 0x6B, 0x80 | UInt8(entry.count)] + entry
        let cueTrack: [UInt8] = [0xF1, 0x88] + [UInt8](repeating: 0xFF, count: 8)
        let positions: [UInt8] = [0xB7, 0x80 | UInt8(cueTrack.count)] + cueTrack
        let time: [UInt8] = [0xB3, 0x88] + [UInt8](repeating: 0xFF, count: 8)
        let point: [UInt8] = [0xBB, 0x80 | UInt8(time.count + positions.count)] + time + positions
        let cues: [UInt8] = [0x1C, 0x53, 0xBB, 0x6B, 0x80 | UInt8(point.count)] + point
        let cluster: [UInt8] = [0x1F, 0x43, 0xB6, 0x75, 0x80]
        let segmentBody = info + tracks + cues + cluster
        let bytes: [UInt8] = [0x1A, 0x45, 0xDF, 0xA3, 0x80, 0x18, 0x53, 0x80, 0x67, 0xFF] + segmentBody
        _ = WebMIndex.parse(bytes)
    }

    // MARK: VP9 configuration

    @Test func outOfRangeColourValuesDoNotTrap() {
        var index = WebMIndex()
        index.width = 3840
        index.height = 2160
        index.colour = WebMIndex.Colour(
            bitsPerChannel: 10, matrixCoefficients: 999, transferCharacteristics: -1, primaries: 300)
        let configuration = VP9Configuration(index: index, hdr: true)
        #expect(configuration.matrix == 255)
        #expect(configuration.transfer == 0)
        #expect(configuration.primaries == 255)
    }
}
