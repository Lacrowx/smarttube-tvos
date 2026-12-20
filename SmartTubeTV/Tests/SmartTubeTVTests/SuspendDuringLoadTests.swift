import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// A page over the player (Go to Channel) suspends it. load() writes the shared queue store's
// playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("Suspending the player")
    @MainActor
    struct SuspendDuringLoadTests {
        @Test("A load stopped by a page over the player starts again on the way back")
        func loadStoppedBySuspendRestarts() async {
            let api = FakePlaybackAPI()
            let video = PlaybackFixtures.video("v")
            await api.answer(.iOS, with: .success(PlaybackFixtures.streamlessInfo(video.id, from: "iOS")))
            await api.hold("iOS \(video.id)")
            let vm = PlaybackFixtures.player(api: api)
            vm.load(video: video)
            let stoppedLoad = vm.session.loadTask
            await api.requestArrived("iOS \(video.id)")

            vm.suspend()
            await api.release("iOS \(video.id)")
            await stoppedLoad?.value
            #expect(vm.playerInfo == nil)

            #expect(vm.restartLoadStoppedBySuspend())
            await vm.session.loadTask?.value

            #expect(await api.requests.filter { $0 == "iOS \(video.id)" }.count == 2)
            #expect(vm.playerInfo?.video.title == "iOS")
            #expect(!vm.restartLoadStoppedBySuspend())
        }

        @Test("The way back goes on where the video was, not where it was saved earlier")
        func restartKeepsPosition() async {
            let api = FakePlaybackAPI()
            let video = PlaybackFixtures.video("restart-\(UUID().uuidString)")
            await api.answer(.iOS, with: .success(PlaybackFixtures.streamlessInfo(video.id, from: "iOS")))
            await VideoStateStore.shared.save(videoId: video.id, position: 20, duration: 100)
            let vm = PlaybackFixtures.player(api: api)
            vm.load(video: video)
            let stoppedLoad = vm.session.loadTask
            vm.currentTime = 70

            vm.suspend()
            await stoppedLoad?.value
            #expect(vm.restartLoadStoppedBySuspend())
            await vm.session.loadTask?.value

            #expect(vm.session.savedPositionToRestore == 70)
            await VideoStateStore.shared.clear(videoId: video.id)
        }

        @Test("An interruption that ends under a page doesn't start the video there")
        func interruptionUnderAPage() {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            vm.currentVideo = PlaybackFixtures.video("v")
            vm.setupAudioSessionObserver()
            vm.wasPlayingBeforeInterruption = true
            vm.isHandlingAudioInterruption = true

            vm.suspend()

            #expect(vm.audioSessionObserver == nil)
            #expect(!vm.wasPlayingBeforeInterruption && !vm.isHandlingAudioInterruption)
        }

        @Test("A load stopped before it began asks nobody and can start again", arguments: [true, false])
        func loadStoppedBeforeItBegan(suspended: Bool) async {
            let api = FakePlaybackAPI()
            let vm = PlaybackFixtures.player(api: api)
            vm.load(video: PlaybackFixtures.video("v"))
            let stoppedLoad = vm.session.loadTask

            if suspended { vm.suspend() } else { vm.close() }
            await stoppedLoad?.value

            #expect(!vm.isLoading)
            #expect(vm.rateObserver == nil && vm.remoteCommandTargets.isEmpty)
            #expect(await api.requests.isEmpty)
        }

        @Test("Suspending a playing video restarts nothing on the way back")
        func playingVideoIsNotRestarted() {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            vm.currentVideo = PlaybackFixtures.video("v")

            vm.suspend()

            #expect(!vm.restartLoadStoppedBySuspend())
        }

        @Test("Suspending stops the upgrade, the item's handlers and a quality switch")
        func suspendStopsWorkThatStartsPlayback() {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            let (gate, opener) = AsyncStream.makeStream(of: Void.self)
            defer { opener.finish() }
            let upgrade = Task<Void, Never> { for await _ in gate {} }
            let itemObserver = Task<Void, Never> { for await _ in gate {} }
            let qualitySwitch = Task<Void, Never> { for await _ in gate {} }
            vm.session.backgroundUpgradeTask = upgrade
            vm.itemObserverTask = itemObserver
            vm.session.work[.qualitySwitch] = qualitySwitch

            vm.suspend()

            #expect(upgrade.isCancelled)
            #expect(itemObserver.isCancelled)
            #expect(qualitySwitch.isCancelled)
        }
    }
}
