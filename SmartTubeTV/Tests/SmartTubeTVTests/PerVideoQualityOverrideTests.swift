import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - PerVideoQualityOverrideTests
//
// The per-video pick overrides AppSettings.preferredQuality for the current video only and survives
// CDN-failure reverts of selectedFormat.

// MARK: - Tests

@Suite("Per-video quality override")
struct PerVideoQualityOverrideTests {

    private func makeFormat(height: Int) -> VideoFormat {
        VideoFormat(
            label: "\(height)p",
            width: height * 16 / 9, height: height, fps: 30,
            mimeType: "video/mp4; codecs=\"avc1.640028\"",
            url: URL(string: "https://example.com/\(height)")
        )
    }

    @Test("Picking a format records perVideoQuality and leaves the default untouched")
    @MainActor
    func pickRecordsIntentWithoutTouchingDefault() {
        let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
        vm.settings.preferredQuality = .q480
        vm.selectFormat(makeFormat(height: 720))
        let mgr = vm.qualityManager
        #expect(mgr.perVideoQuality == .q720)
        #expect(vm.settings.preferredQuality == .q480)
        #expect(mgr.effectiveQuality(preferred: .q480) == .q720)
    }

    @Test("Picking a 4320p or 2880p entry records the highest tier")
    @MainActor
    func pickAbove2160CountsAsHighestTier() {
        let mgr = PlaybackQualityManager()
        _ = mgr.pick(makeFormat(height: 4320))
        #expect(mgr.perVideoQuality == .q2160)
        _ = mgr.pick(makeFormat(height: 2880))
        #expect(mgr.perVideoQuality == .q2160)
    }

    @Test("Explicitly picking Auto overrides a non-auto default")
    @MainActor
    func explicitAutoOverridesDefault() {
        let mgr = PlaybackQualityManager()
        _ = mgr.pick(nil)
        #expect(mgr.perVideoQuality == .auto)
        #expect(mgr.effectiveQuality(preferred: .q480) == .auto)
    }

    @Test("With no pick, effectiveQuality falls back to the persisted default")
    @MainActor
    func noPickFallsBackToDefault() {
        let mgr = PlaybackQualityManager()
        #expect(mgr.perVideoQuality == nil)
        #expect(mgr.effectiveQuality(preferred: .q480) == .q480)
    }

    @Test("The next video starts at the default, without the last one's pick or H.264 cap (#136)")
    @MainActor
    func nextVideoStartsAtTheDefault() async {
        var settings = AppSettings()
        settings.historyState = .disabled
        settings.preferredQuality = .q480
        let api = FakePlaybackAPI()
        await api.hold("iOS next")
        let vm = PlaybackViewModel(api: api, preloadCache: FakePreloadCache(), settings: settings)
        _ = vm.qualityManager.pick(makeFormat(height: 1080))
        vm.qualityManager.hasAppliedH264Cap = true
        #expect(vm.qualityManager.effectiveQuality(preferred: .q480) == .q1080)

        vm.load(video: PlaybackFixtures.video("next"))

        #expect(vm.qualityManager.perVideoQuality == nil)
        #expect(vm.qualityManager.effectiveQuality(preferred: .q480) == .q480)
        #expect(!vm.qualityManager.hasAppliedH264Cap)
        vm.close()
        await api.release("iOS next")
    }

    @Test("selectEffectiveFormat prefers the per-video pick over the default")
    @MainActor
    func cdnRevertRestoresPerVideoPick() {
        let mgr = PlaybackQualityManager()
        mgr.availableFormats = [makeFormat(height: 1080), makeFormat(height: 720), makeFormat(height: 480)]
        _ = mgr.pick(makeFormat(height: 720))
        mgr.selectedFormat = nil  // simulate CDN-failure revert
        mgr.selectEffectiveFormat(preferred: .q1080)
        #expect(mgr.selectedFormat?.height == 720)
    }

    @Test("selectEffectiveFormat uses the default when no pick exists")
    @MainActor
    func cdnRevertUsesDefaultWithoutPick() {
        let mgr = PlaybackQualityManager()
        mgr.availableFormats = [makeFormat(height: 1080), makeFormat(height: 720), makeFormat(height: 480)]
        mgr.selectEffectiveFormat(preferred: .q720)
        #expect(mgr.selectedFormat?.height == 720)
    }
}
