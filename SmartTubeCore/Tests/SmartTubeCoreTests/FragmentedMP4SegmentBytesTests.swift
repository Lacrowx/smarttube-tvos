import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - FragmentedMP4SegmentBytesTests
//
// `mediaSegment` builds its output in one buffer. These tests pin its bytes to the original
// box-by-box construction, kept here as the reference.

@Suite("Fragmented MP4 media segment bytes")
struct FragmentedMP4SegmentBytesTests {

    /// The original construction: moof, then `box("mdat", frames joined)`.
    private func reference(sequence: UInt32, frames: [WebMFrame], endMs: Int64) -> [UInt8] {
        guard let first = frames.first else { return [] }
        func moof(dataOffset: Int32) -> [UInt8] {
            var mfhd = FragmentedMP4.Writer()
            mfhd.u32(sequence)
            var tfhd = FragmentedMP4.Writer()
            tfhd.u32(FragmentedMP4.trackID)
            var tfdt = FragmentedMP4.Writer()
            tfdt.u64(UInt64(max(0, first.timeMs)))
            var trun = FragmentedMP4.Writer()
            trun.u32(UInt32(frames.count))
            trun.u32(UInt32(bitPattern: dataOffset))
            for (position, frame) in frames.enumerated() {
                let next = position + 1 < frames.count ? frames[position + 1].timeMs : endMs
                trun.u32(UInt32(clamping: max(1, next - frame.timeMs)))
                trun.u32(UInt32(frame.data.count))
                trun.u32(frame.isKey ? 0x0200_0000 : 0x0101_0000)
            }
            let traf = FragmentedMP4.box(
                "traf",
                FragmentedMP4.fullBox("tfhd", flags: 0x02_0000, tfhd.bytes)
                    + FragmentedMP4.fullBox("tfdt", version: 1, tfdt.bytes)
                    + FragmentedMP4.fullBox("trun", flags: 0x00_0701, trun.bytes))
            return FragmentedMP4.box("moof", FragmentedMP4.fullBox("mfhd", mfhd.bytes) + traf)
        }
        let moofSize = moof(dataOffset: 0).count
        var mdat: [UInt8] = []
        for frame in frames { mdat += frame.data }
        return moof(dataOffset: Int32(moofSize + 8)) + FragmentedMP4.box("mdat", mdat)
    }

    private func frames(_ count: Int, sizes: (Int) -> Int) -> [WebMFrame] {
        let source = [UInt8]((0..<10_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        var offset = 0
        return (0..<count).map { number in
            let size = sizes(number)
            defer { offset += size }
            return WebMFrame(
                timeMs: Int64(number * 40) - 80, isKey: number % 12 == 0, data: source[offset..<offset + size])
        }
    }

    @Test(arguments: [1, 2, 25])
    func bytesMatchTheReference(frameCount: Int) {
        let input = frames(frameCount) { 1 + ($0 * 37) % 300 }
        #expect(
            FragmentedMP4.mediaSegment(sequence: 7, frames: input, endMs: 5000)
                == reference(sequence: 7, frames: input, endMs: 5000))
    }

    @Test func emptyFramesGiveNothing() {
        #expect(FragmentedMP4.mediaSegment(sequence: 1, frames: [], endMs: 0).isEmpty)
    }
}
