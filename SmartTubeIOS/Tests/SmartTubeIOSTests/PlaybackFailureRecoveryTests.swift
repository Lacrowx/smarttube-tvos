import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - PlaybackFailureRecoveryTests

@Suite("Reloading a video whose stream failed mid-play")
struct PlaybackFailureRecoveryTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    /// The answers for failures of `videoId` at these seconds after `start`, in order.
    private func answers(
        _ recovery: inout PlaybackFailureRecovery, videoId: String, at seconds: [TimeInterval]
    ) -> [Bool] {
        seconds.map { recovery.shouldReload(videoId: videoId, now: start.addingTimeInterval($0)) }
    }

    @Test("A video is reloaded at most twice in quick succession")
    func budget() {
        var recovery = PlaybackFailureRecovery()
        #expect(answers(&recovery, videoId: "a", at: [0, 10, 20]) == [true, true, false])
    }

    @Test("A failure after the video played well for a while gets a fresh try")
    func windowPasses() {
        var recovery = PlaybackFailureRecovery()
        let later = 10 + PlaybackFailureRecovery.window
        #expect(answers(&recovery, videoId: "a", at: [0, 10, later]) == [true, true, true])
    }

    @Test("Another video starts with the full budget")
    func otherVideo() {
        var recovery = PlaybackFailureRecovery()
        _ = answers(&recovery, videoId: "a", at: [0, 0])
        #expect(answers(&recovery, videoId: "b", at: [0, 0, 0]) == [true, true, false])
    }
}
