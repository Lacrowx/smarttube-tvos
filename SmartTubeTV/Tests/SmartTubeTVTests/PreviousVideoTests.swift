import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// load() writes the shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("Previous Video")
    @MainActor
    struct PreviousVideoTests {
        @Test("Previous Video steps back through the history instead of bouncing between two videos")
        func previousStepsBack() async {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            let (a, b, c) = (PlaybackFixtures.video("a"), PlaybackFixtures.video("b"), PlaybackFixtures.video("c"))
            vm.load(video: a)
            vm.load(video: b)
            vm.load(video: c)

            vm.playPrevious()
            #expect(vm.currentVideo?.id == b.id)
            vm.playPrevious()
            #expect(vm.currentVideo?.id == a.id)
            #expect(!vm.hasPrevious)
            await vm.session.loadTask?.value
        }

        @Test("Reloading the same video adds nothing to the history")
        func sameVideoReloadAddsNothing() async {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            let video = PlaybackFixtures.video("a")
            vm.load(video: video)
            await vm.session.loadTask?.value

            vm.load(video: video)

            #expect(vm.history.isEmpty)
            #expect(!vm.hasPrevious)
            await vm.session.loadTask?.value
        }
    }
}
