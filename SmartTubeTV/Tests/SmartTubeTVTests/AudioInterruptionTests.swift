import AVFoundation
import Foundation
import Testing
import UIKit

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - AudioInterruptionTests
//
// Regression: an audio session interruption pauses playback without the rate observer reading rate 0 as a
// stall, and resumes cleanly on .ended with shouldResume.

@Suite("Audio interruption — flags & rate-observer guard (#244)")
@MainActor
struct AudioInterruptionFlagTests {

    @Test("A rate drop during an audio interruption is no stall; the same drop without one is")
    func rateDropDuringInterruptionIsNoStall() {
        let vm = PlaybackViewModel()
        vm.isPlaying = true
        vm.isHandlingAudioInterruption = true
        #expect(!vm.rateDropIsUnexpected(newRate: 0))

        vm.isHandlingAudioInterruption = false
        #expect(vm.rateDropIsUnexpected(newRate: 0))
    }

    @Test("A rate drop in the last second or while paused is no stall")
    func rateDropAtEndIsNoStall() {
        let vm = PlaybackViewModel()
        vm.isPlaying = true
        vm.duration = 15.3
        vm.currentTime = 14.0
        #expect(vm.rateDropIsUnexpected(newRate: 0))
        #expect(!vm.rateDropIsUnexpected(newRate: 1))

        vm.currentTime = 15.0
        #expect(!vm.rateDropIsUnexpected(newRate: 0))

        vm.currentTime = 10
        vm.isPlaying = false
        #expect(!vm.rateDropIsUnexpected(newRate: 0))
    }
}

// Every view model in the process observes the interruption notifications: beside the other player suites
// they would pause those suites' players.
extension CurrentQueueStoreSharedSuites {
    @Suite("Audio interruption — AVAudioSession notification handling (#244)", .timeLimit(.minutes(1)))
    @MainActor
    struct AudioInterruptionNotificationTests {

        @Test("Interruption .began pauses the player and sets interruption flags")
        func interruptionBeganPausesAndSetsFlags() async {
            let vm = PlaybackViewModel()
            vm.isPlaying = true

            NotificationCenter.default.post(
                name: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
            )

            await waitUntil { vm.isHandlingAudioInterruption }

            #expect(vm.wasPlayingBeforeInterruption)
            #expect(!vm.isPlaying)
        }

        @Test("Interruption .ended with shouldResume resumes playback")
        func interruptionEndedResumesWhenShouldResume() async {
            let vm = PlaybackViewModel()
            vm.isPlaying = true

            NotificationCenter.default.post(
                name: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
            )

            await waitUntil { vm.isHandlingAudioInterruption }

            NotificationCenter.default.post(
                name: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                userInfo: [
                    AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                    AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue,
                ]
            )

            await waitUntil { !vm.isHandlingAudioInterruption }

            #expect(vm.isPlaying, "playback resumes after .ended with shouldResume")
        }

        @Test("An interruption after stop() and resume() (Shorts leaving and coming back) is still handled")
        func interruptionAfterStopAndResumeIsHandled() async {
            let vm = PlaybackViewModel()
            vm.player.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")))
            vm.stop()
            vm.resume()
            #expect(vm.audioSessionObserver != nil)

            NotificationCenter.default.post(
                name: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
            )

            // The suite's time limit bounds this wait when the observer is missing.
            await waitUntil { vm.isHandlingAudioInterruption }
        }
    }
}
