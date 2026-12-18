import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - PerVideoQualityOverrideTests
//
// The per-video pick overrides AppSettings.preferredQuality for the current video only and survives
// CDN-failure reverts of selectedFormat.

// MARK: - Mocks

private final class MockPlayer: PlayerItemSwappable {
    func replaceCurrentItem(with item: AVPlayerItem?) {}
}

@MainActor
private final class MockQualityDelegate: QualityContext, QualityEventHandler {
    var playerInfo: PlayerInfo?
    var settings = AppSettings()
    var currentVideo: Video?
    var currentTime: TimeInterval = 0
    var isQualityChangePending = false
    func qualityItemWillPlay(from url: URL) {}
    func qualityItemDidBecomeReady(_ item: AVPlayerItem, seekTo: TimeInterval) {}
    func qualityItemDidFail(error: Error?, quality: AppSettings.VideoQuality, hasAppliedH264Cap: Bool) async {}
    func qualitySelectDASHFormat(videoURL: URL, audioURL: URL, seekTo: TimeInterval) async {}
}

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

    @MainActor
    private func makeManager(
        default quality: AppSettings.VideoQuality
    )
        -> (PlaybackQualityManager, MockQualityDelegate)
    {
        let mgr = PlaybackQualityManager(player: MockPlayer())
        let delegate = MockQualityDelegate()
        delegate.settings.preferredQuality = quality
        mgr.delegate = delegate
        return (mgr, delegate)  // caller keeps delegate alive (mgr.delegate is weak)
    }

    @Test("Picking a format records perVideoQuality and leaves the default untouched")
    @MainActor
    func pickRecordsIntentWithoutTouchingDefault() {
        let (mgr, delegate) = makeManager(default: .q480)
        mgr.selectFormat(makeFormat(height: 720))
        #expect(mgr.perVideoQuality == .q720)
        #expect(delegate.settings.preferredQuality == .q480)
        #expect(mgr.effectiveQuality == .q720)
    }

    @Test("Picking a 4320p or 2880p entry records the highest tier")
    @MainActor
    func pickAbove2160CountsAsHighestTier() {
        let (mgr, delegate) = makeManager(default: .auto)
        _ = delegate
        mgr.selectFormat(makeFormat(height: 4320))
        #expect(mgr.perVideoQuality == .q2160)
        mgr.selectFormat(makeFormat(height: 2880))
        #expect(mgr.perVideoQuality == .q2160)
    }

    @Test("Explicitly picking Auto overrides a non-auto default")
    @MainActor
    func explicitAutoOverridesDefault() {
        let (mgr, delegate) = makeManager(default: .q480)
        mgr.selectFormat(nil)
        _ = delegate  // keep weak delegate alive through the assertions
        #expect(mgr.perVideoQuality == .auto)
        #expect(mgr.effectiveQuality == .auto)
    }

    @Test("With no pick, effectiveQuality falls back to the persisted default")
    @MainActor
    func noPickFallsBackToDefault() {
        let (mgr, delegate) = makeManager(default: .q480)
        _ = delegate
        #expect(mgr.perVideoQuality == nil)
        #expect(mgr.effectiveQuality == .q480)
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
        vm.qualityManager.selectFormat(makeFormat(height: 1080))
        vm.qualityManager.hasAppliedH264Cap = true
        #expect(vm.qualityManager.effectiveQuality == .q1080)

        vm.load(video: PlaybackFixtures.video("next"))

        #expect(vm.qualityManager.perVideoQuality == nil)
        #expect(vm.qualityManager.effectiveQuality == .q480)
        #expect(!vm.qualityManager.hasAppliedH264Cap)
        vm.close()
        await api.release("iOS next")
    }

    @Test("setSelectedFormatForCurrentPreference prefers the per-video pick over the default")
    @MainActor
    func cdnRevertRestoresPerVideoPick() {
        let (mgr, delegate) = makeManager(default: .q1080)
        mgr.availableFormats = [makeFormat(height: 1080), makeFormat(height: 720), makeFormat(height: 480)]
        mgr.selectFormat(makeFormat(height: 720))
        mgr.selectedFormat = nil  // simulate CDN-failure revert
        mgr.setSelectedFormatForCurrentPreference()
        _ = delegate
        #expect(mgr.selectedFormat?.height == 720)
    }

    @Test("setSelectedFormatForCurrentPreference uses the default when no pick exists")
    @MainActor
    func cdnRevertUsesDefaultWithoutPick() {
        let (mgr, delegate) = makeManager(default: .q720)
        mgr.availableFormats = [makeFormat(height: 1080), makeFormat(height: 720), makeFormat(height: 480)]
        mgr.setSelectedFormatForCurrentPreference()
        _ = delegate
        #expect(mgr.selectedFormat?.height == 720)
    }
}
