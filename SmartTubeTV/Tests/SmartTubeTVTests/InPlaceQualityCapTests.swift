import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - InPlaceQualityCapTests
//
// The AV1 playlist and the WebM remux item declare their own peak bitrates. A quality pick on
// them caps the resolution only: a fixed bitrate cap could exclude the very rung picked.

@Suite("In-place quality cap")
@MainActor
struct InPlaceQualityCapTests {
    @Test("cancel() clears the H.264 cap")
    func cancelClearsH264Cap() {
        let manager = PlaybackQualityManager()
        manager.hasAppliedH264Cap = true
        manager.cancel()
        #expect(!manager.hasAppliedH264Cap)
    }

    @Test func pickCapsResolutionOnly() {
        let item = AVPlayerItem(url: URL(string: "https://example.com/master.m3u8")!)
        item.preferredPeakBitRate = 1_000_000
        item.capResolution(at: 2160)
        #expect(item.preferredMaximumResolution.height == 2160)
        #expect(item.preferredPeakBitRate == 0)
    }

    @Test func autoClearsTheCap() {
        let item = AVPlayerItem(url: URL(string: "https://example.com/master.m3u8")!)
        item.capResolution(at: 1440)
        item.capResolution(at: nil)
        #expect(item.preferredMaximumResolution == .zero)
        #expect(item.preferredPeakBitRate == 0)
    }

    @Test("A pick for an item that holds every height keeps that item")
    func pickKeepsTheItem() {
        let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
        let item = AVPlayerItem(url: URL(fileURLWithPath: "/dev/null"))
        vm.player.replaceCurrentItem(with: item)
        vm.route = PlaybackRoute(.av1(blocked: false))
        vm.selectFormat(
            VideoFormat(
                label: "1440p", width: 2560, height: 1440, fps: 60, mimeType: "video/mp4; codecs=\"av01.0.13M.10\"",
                url: URL(string: "https://example.com/1440")))
        #expect(vm.player.currentItem === item)
        #expect(item.preferredMaximumResolution.height == 1440)
        #expect(!vm.isQualityChangePending)
    }
}
