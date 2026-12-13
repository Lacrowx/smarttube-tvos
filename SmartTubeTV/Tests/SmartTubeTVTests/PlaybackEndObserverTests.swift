import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Playback end observer")
@MainActor
struct PlaybackEndObserverTests {
    private func endingViewModel() -> PlaybackViewModel {
        let vm = PlaybackViewModel()
        vm.settings.loopEnabled = false
        vm.settings.shuffleEnabled = false
        vm.settings.autoplayEnabled = false
        vm.currentVideo = Video(id: "end-1", title: "Video", channelTitle: "Ch")
        vm.relatedVideos = []
        return vm
    }

    @Test("The end of the player's current item ends the video")
    func currentItemEnds() {
        let vm = endingViewModel()
        let item = AVPlayerItem(url: URL(fileURLWithPath: "/dev/null"))
        vm.player.replaceCurrentItem(with: item)

        vm.itemDidPlayToEnd(item)

        #expect(vm.videoEnded)
    }

    @Test("The end of an item the player no longer holds is ignored")
    func foreignItemIsIgnored() {
        let vm = endingViewModel()
        vm.player.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")))
        let replaced = AVPlayerItem(url: URL(fileURLWithPath: "/dev/zero"))

        vm.itemDidPlayToEnd(replaced)
        vm.itemDidPlayToEnd(nil)

        #expect(!vm.videoEnded)
    }
}
