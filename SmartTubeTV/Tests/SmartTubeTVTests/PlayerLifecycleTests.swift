import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Player lifecycle")
@MainActor
struct PlayerLifecycleTests {
    @Test("Coming back to a paused player re-installs the observers suspend removed")
    func reattachRestoresObservers() {
        let vm = PlaybackViewModel()
        vm.player.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")))
        vm.suspend()
        #expect(vm.rateObserver == nil)
        #expect(vm.endObserverTask == nil)

        vm.reattach()

        #expect(vm.rateObserver != nil)
        #expect(vm.endObserverTask != nil)
        #expect(vm.playbackFailureObserverTask != nil)
        #expect(!vm.isPlaying)
    }

    @Test("Closing the player releases its item, timer and observers")
    func closeTearsDown() {
        let vm = PlaybackViewModel()
        vm.currentVideo = Video(id: "close-1", title: "Video", channelTitle: "Ch")
        vm.player.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")))
        vm.setSleepTimer(minutes: 15)

        vm.close()

        #expect(vm.player.currentItem == nil)
        #expect(vm.parkedVideoId == nil)
        #expect(vm.sleepTimerMinutes == nil)
        #expect(vm.endObserverTask == nil)
        #expect(vm.rateObserver == nil)
    }

    @Test("Closing takes the player out of Apple's player view while its item is still there")
    func closeDetachesPlayerViewFirst() {
        let vm = PlaybackViewModel()
        vm.player.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")))
        var hadItem: Bool?
        vm.detachPlayerView = { [weak vm] in hadItem = vm?.player.currentItem != nil }

        vm.close()

        #expect(hadItem == true)
    }

    @Test("A video paused by going to the background is no stall, and plays again on return")
    func backgroundPause() throws {
        let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
        vm.player.replaceCurrentItem(with: AVPlayerItem(url: try PlaybackFixtures.localAudioFile(seconds: 5)))
        vm.player.rate = 1
        vm.isPlaying = true

        vm.handleBackground()
        #expect(vm.player.rate == 0)
        #expect(!vm.rateDropIsUnexpected(newRate: 0))

        vm.handleForeground()
        #expect(vm.player.rate == 1)
        #expect(vm.isPlaying)
        vm.close()
    }

    @Test("Apple's player stays paused after the background, and so does a video stopped there")
    func backgroundPauseThatStays() throws {
        let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
        vm.player.replaceCurrentItem(with: AVPlayerItem(url: try PlaybackFixtures.localAudioFile(seconds: 5)))
        vm.transportIsSystemOwned = true
        vm.isPlaying = true
        vm.handleBackground()
        vm.handleForeground()
        #expect(vm.player.rate == 0)

        vm.transportIsSystemOwned = false
        vm.isPlaying = true
        vm.handleBackground()
        vm.stop()
        vm.handleForeground()
        #expect(vm.player.rate == 0)
        vm.close()
    }
}
