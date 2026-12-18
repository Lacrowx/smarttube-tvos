import AVFoundation
import Foundation
import Observation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// A quality switch hands its item to a player that never loads it here, so the item stays
// neither ready nor failed: the switch must give up after its deadline and report a failure.

private final class SilentPlayer: PlayerItemSwappable {
    func replaceCurrentItem(with item: AVPlayerItem?) {}
}

@MainActor
@Observable
private final class FailureRecordingDelegate: QualityContext, QualityEventHandler {
    var playerInfo: PlayerInfo?
    var settings = AppSettings()
    var currentTime: TimeInterval = 0
    var isSwappingItem = false
    var isQualityChangePending = false
    var failures: [NSError] = []
    func qualityItemWillPlay(from url: URL) {}
    func qualityItemDidBecomeReady(_ item: AVPlayerItem, seekTo: TimeInterval) {}
    func qualityItemDidFail(error: Error?, quality: AppSettings.VideoQuality, hasAppliedH264Cap: Bool) {
        failures.append((error as? NSError) ?? NSError(domain: "none", code: 0))
    }
    func qualitySelectDASHFormat(videoURL: URL, audioURL: URL, seekTo: TimeInterval) {}
}

@Suite("Quality switch deadline")
@MainActor
struct QualitySwitchDeadlineTests {
    private func manager(_ delegate: FailureRecordingDelegate) -> PlaybackQualityManager {
        let manager = PlaybackQualityManager(player: SilentPlayer())
        manager.itemReadyDeadline = .milliseconds(20)
        manager.delegate = delegate
        delegate.playerInfo = PlayerInfo(
            video: Video(id: "v", title: "V", channelTitle: "C"), formats: [],
            hlsURL: URL(string: "https://example.invalid/master.m3u8"), dashURL: nil, captionTracks: [],
            trackingURLs: nil, endCards: [])
        return manager
    }

    @Test("An HLS switch whose item never loads fails and asks for fresh stream URLs")
    func hlsSwitchTimesOut() async {
        let delegate = FailureRecordingDelegate()
        let manager = manager(delegate)

        await manager.reloadHLSItem(seekTo: 0, quality: .q720)
        await waitUntil { !delegate.failures.isEmpty }

        // The refused-URL code: qualityRecoveryAction turns it into `.retry403Recovery`.
        #expect(delegate.failures.map(\.code) == [NSURLErrorNoPermissionsToReadFile])
    }

    @Test("The H.264-capped retry gives up the same way")
    func cappedSwitchTimesOut() async {
        let delegate = FailureRecordingDelegate()
        let manager = manager(delegate)

        await manager.reloadHLSItemH264Capped(seekTo: 0)
        await waitUntil { !delegate.failures.isEmpty }

        #expect(delegate.failures.map(\.code) == [NSURLErrorNoPermissionsToReadFile])
    }
}
