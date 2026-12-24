import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("The TV's mode switch at the start of a video")
@MainActor
struct DisplaySwitchTests {
    /// A TV that switches its mode for the first `polls` times it is asked.
    @MainActor
    private final class SwitchingTV {
        private let polls: Int
        private(set) var asked = 0
        /// Whether the video already played at any of those times.
        private(set) var playedMeanwhile = false
        weak var player: PlaybackViewModel?

        init(polls: Int) { self.polls = polls }

        var displaySwitch: DisplaySwitch {
            DisplaySwitch(isPending: { _ in
                self.asked += 1
                self.playedMeanwhile = self.playedMeanwhile || self.player?.isPlaying == true
                return self.asked <= self.polls
            })
        }
    }

    private func start(on tv: SwitchingTV, paused: Bool = false) async -> PlaybackViewModel {
        let scripted = ScriptedPlayer(
            items: [], passing: [PlaybackTuning.displaySwitchPollInterval], displaySwitch: tv.displaySwitch)
        let vm = scripted.vm
        tv.player = vm
        let video = PlaybackFixtures.video("v")
        vm.currentVideo = video
        vm.session.startsPaused = paused
        let item = AVPlayerItem(asset: AVMutableComposition())
        vm.player.replaceCurrentItem(with: item)
        await vm.didStartPlayback(
            item, video: video, info: PlaybackFixtures.streamlessInfo(video.id, from: "iOS"),
            route: PlaybackRoute(.regular(hls: true)))
        return vm
    }

    @Test("A video starts once the TV has switched")
    func waitsForTheSwitch() async {
        let tv = SwitchingTV(polls: 3)
        let vm = await start(on: tv)
        #expect(tv.asked == 4)
        #expect(!tv.playedMeanwhile)
        #expect(vm.isPlaying)
    }

    @Test("A switch that never ends holds a video up for 5 seconds")
    func givesUpWaiting() async {
        let tv = SwitchingTV(polls: .max)
        let vm = await start(on: tv)
        #expect(tv.asked == 101)
        #expect(vm.isPlaying)
    }

    @Test("A video that stays paused doesn't wait")
    func pausedVideo() async {
        let tv = SwitchingTV(polls: 3)
        let vm = await start(on: tv, paused: true)
        #expect(tv.asked == 0)
        #expect(!vm.isPlaying)
    }

    @Test("A stream that fails while the TV switches is loaded again once the switch ends")
    func failsMeanwhile() async {
        weak var player: PlaybackViewModel?
        let scripted = ScriptedPlayer(
            items: [], passing: [PlaybackTuning.displaySwitchPollInterval],
            displaySwitch: DisplaySwitch(isPending: { _ in
                guard let player, player.itemFailedBeforeStart == nil else { return false }
                NotificationCenter.default.post(
                    name: AVPlayerItem.failedToPlayToEndTimeNotification, object: player.player.currentItem)
                return true
            }))
        let vm = scripted.vm
        player = vm
        vm.setupPlaybackFailureObservers()
        let video = PlaybackFixtures.video("v")
        vm.currentVideo = video
        let item = AVPlayerItem(asset: AVMutableComposition())
        vm.player.replaceCurrentItem(with: item)
        await vm.didStartPlayback(
            item, video: video, info: PlaybackFixtures.streamlessInfo(video.id, from: "iOS"),
            route: PlaybackRoute(.regular(hls: true)))

        #expect(vm.session.exhaustiveRetryTask != nil)
        #expect(vm.itemFailedBeforeStart == nil)
        vm.close()
    }

    @Test("A request is pending until the TV has had time to report its switch and has ended it")
    func request() {
        let now = ContinuousClock.now
        let sent = DisplaySwitch.Request.sent(at: now)
        #expect(DisplaySwitch.Request.beingWorkedOut.isPending(tvIsSwitching: false, now: now))
        #expect(sent.isPending(tvIsSwitching: false, now: now + .milliseconds(100)))
        #expect(!sent.isPending(tvIsSwitching: false, now: now + .milliseconds(200)))
        #expect(sent.isPending(tvIsSwitching: true, now: now + .seconds(2)))
        #expect(DisplaySwitch.Request.unchanged.isPending(tvIsSwitching: true, now: now))
        #expect(!DisplaySwitch.Request.unchanged.isPending(tvIsSwitching: false, now: now))
    }
}
