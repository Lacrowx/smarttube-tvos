import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - InPlaceQualityCapTests
//
// The AV1 playlist and the WebM remux item declare their own peak bitrates. A quality pick on
// them caps the resolution only: a fixed bitrate cap could exclude the very rung picked.

private final class MockPlayer: PlayerItemSwappable {
    func replaceCurrentItem(with item: AVPlayerItem?) {}
}

@Suite("In-place quality cap")
@MainActor
struct InPlaceQualityCapTests {

    private func format(height: Int) -> VideoFormat {
        VideoFormat(
            label: "\(height)p", width: height * 16 / 9, height: height, fps: 60,
            mimeType: "video/mp4; codecs=\"av01.0.13M.10\"", url: URL(string: "https://example.com/\(height)"))
    }

    @Test("cancel() and reset() clear the H.264 cap, so the next video doesn't start capped (#136)")
    func cancelAndResetClearH264Cap() {
        let manager = PlaybackQualityManager(player: MockPlayer())
        manager.hasAppliedH264Cap = true
        manager.cancel()
        #expect(!manager.hasAppliedH264Cap)

        manager.hasAppliedH264Cap = true
        manager.reset()
        #expect(!manager.hasAppliedH264Cap)
    }

    @Test func pickCapsResolutionOnly() {
        let manager = PlaybackQualityManager(player: MockPlayer())
        let item = AVPlayerItem(url: URL(string: "https://example.com/master.m3u8")!)
        item.preferredPeakBitRate = 1_000_000
        manager.selectFormat(format(height: 2160), inPlace: item)
        #expect(item.preferredMaximumResolution.height == 2160)
        #expect(item.preferredPeakBitRate == 0)
    }

    @Test func autoClearsTheCap() {
        let manager = PlaybackQualityManager(player: MockPlayer())
        let item = AVPlayerItem(url: URL(string: "https://example.com/master.m3u8")!)
        manager.selectFormat(format(height: 1440), inPlace: item)
        manager.selectFormat(nil, inPlace: item)
        #expect(item.preferredMaximumResolution == .zero)
        #expect(item.preferredPeakBitRate == 0)
    }
}
