import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// A stream attempt swaps its item in before it knows the item plays: when the upgrade from the
// progressive file fails, the progressive item must come back. (A failing attempt that needs no
// network waits out the 30 s item timeout, so these start from what it leaves behind.)
@Suite("Upgrade from the progressive file")
@MainActor
struct ProgressiveUpgradeTests {
    private func playerOnProgressiveFile() async throws -> (PlaybackViewModel, AVPlayerItem) {
        let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
        vm.currentVideo = PlaybackFixtures.video("v")
        let progressive = AVPlayerItem(url: try PlaybackFixtures.localAudioFile(seconds: 1))
        vm.player.replaceCurrentItem(with: progressive)
        for await status in progressive.statusStream(timeout: .seconds(10)) where status != .unknown { break }
        try #require(progressive.status == .readyToPlay)
        return (vm, progressive)
    }

    @Test("A failed upgrade puts the progressive file back")
    func failedUpgradeRestoresProgressiveItem() async throws {
        let (vm, progressive) = try await playerOnProgressiveFile()
        let generation = vm.session.generation
        vm.player.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")))

        vm.restoreProgressiveItem(progressive, generation: generation)

        #expect(vm.player.currentItem === progressive)
    }

    @Test("A failed upgrade leaves a newer load's item in place")
    func failedUpgradeKeepsNewerLoad() async throws {
        let (vm, progressive) = try await playerOnProgressiveFile()
        let generation = vm.session.generation
        let newer = AVPlayerItem(url: URL(fileURLWithPath: "/dev/null"))
        vm.player.replaceCurrentItem(with: newer)
        vm.session = PlaybackSession(generation: generation + 1)

        vm.restoreProgressiveItem(progressive, generation: generation)

        #expect(vm.player.currentItem === newer)
    }
}
