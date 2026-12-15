import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// A refused quality switch reloads the video through the fallback clients; leaving the player
// must end that reload like any other.
@Suite("Quality switch recovery tied to the load")
@MainActor
struct QualitySwitchRecoveryTests {
    @Test("stop() during the recovery of a refused quality switch ends it")
    func stopEndsRecovery() async {
        let api = FakePlaybackAPI()
        let video = PlaybackFixtures.video("v")
        await api.hold("VisionOS \(video.id)")
        let vm = PlaybackFixtures.player(api: api)
        vm.currentVideo = video
        vm.isQualityChangePending = true
        // What a switch whose item never loads reports (`failSwitchIfNotReady`).
        let refused = NSError(domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile)

        let switchObserver = Task {
            await vm.qualityItemDidFail(error: refused, quality: .q720, hasAppliedH264Cap: false)
        }
        await api.requestArrived("VisionOS \(video.id)")
        vm.stop()
        await api.release("VisionOS \(video.id)")
        await switchObserver.value
        await vm.session.exhaustiveRetryTask?.value

        #expect(await api.requests == ["VisionOS \(video.id)"])
        #expect(!vm.isQualityChangePending)
        #expect(!vm.isLoading)
    }
}
