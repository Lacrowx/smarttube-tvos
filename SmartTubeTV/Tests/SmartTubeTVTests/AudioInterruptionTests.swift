import AVFoundation
import Foundation
import Testing
import UIKit

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - AudioInterruptionTests
//
// Regression tests for task #244: an AVAudioSession interruption (e.g. another
// app taking the audio session) must pause playback WITHOUT the
// rate-observer's stall detection/recovery misinterpreting the resulting
// rate→0 as a playback stall, and must resume cleanly when the interruption
// ends with shouldResume.

@Suite("Audio interruption — flags & rate-observer guard (#244)")
@MainActor
struct AudioInterruptionFlagTests {

    @Test("Interruption flags default to false")
    func interruptionFlagsDefaultToFalse() {
        let vm = PlaybackViewModel()
        #expect(vm.isHandlingAudioInterruption == false)
        #expect(vm.wasPlayingBeforeInterruption == false)
    }

    @Test("A rate drop during an audio interruption is no stall; the same drop without one is")
    func rateDropDuringInterruptionIsNoStall() {
        let vm = PlaybackViewModel()
        vm.isPlaying = true
        vm.isHandlingAudioInterruption = true
        #expect(!vm.rateDropIsUnexpected(newRate: 0))

        vm.isHandlingAudioInterruption = false
        #expect(vm.rateDropIsUnexpected(newRate: 0))
    }

    @Test("A rate drop in the last second, during an item swap or while paused is no stall")
    func rateDropAtEndOrSwapIsNoStall() {
        let vm = PlaybackViewModel()
        vm.isPlaying = true
        vm.duration = 15.3
        vm.currentTime = 14.0
        #expect(vm.rateDropIsUnexpected(newRate: 0))
        #expect(!vm.rateDropIsUnexpected(newRate: 1))

        vm.currentTime = 15.0
        #expect(!vm.rateDropIsUnexpected(newRate: 0))

        vm.currentTime = 10
        vm.isSwappingItem = true
        #expect(!vm.rateDropIsUnexpected(newRate: 0))

        vm.isSwappingItem = false
        vm.isPlaying = false
        #expect(!vm.rateDropIsUnexpected(newRate: 0))
    }
}

// Serialized: every view model observes the interruption notifications.
@Suite("Audio interruption — AVAudioSession notification handling (#244)", .serialized, .timeLimit(.minutes(1)))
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
}
