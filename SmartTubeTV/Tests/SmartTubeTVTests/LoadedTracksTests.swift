import AVFoundation
import Foundation
import Testing

@testable import SmartTubeTV

// MARK: - LoadedTracksTests
//
// `LoadedTracks.load` races the two track loads against a timeout; a failed load gives
// `nil` without waiting for the timeout.

@Suite("Track loading with a timeout")
struct LoadedTracksTests {

    @Test func aFailedLoadGivesNilBeforeTheTimeout() async {
        let missing = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(UUID()).mp4")
        let started = ContinuousClock.now
        let tracks = await LoadedTracks.load(
            video: AVURLAsset(url: missing), audio: AVURLAsset(url: missing), timeout: .seconds(30))
        #expect(tracks == nil)
        #expect(ContinuousClock.now - started < .seconds(30))
    }
}
