import Foundation
import MediaPlayer
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Remote command targets")
@MainActor
struct RemoteCommandTargetsTests {
    @Test("A player remembers the targets it added, once per command, and can drop only those")
    func tracksOwnTargets() {
        let vm = PlaybackViewModel()
        vm.setupRemoteCommandCenter()
        vm.setupRemoteCommandCenter()
        #expect(vm.remoteCommandTargets.count == 8)

        vm.removeOwnRemoteCommandTargets()

        #expect(vm.remoteCommandTargets.isEmpty)
    }

    @Test("Suspending or stopping a player drops only the targets it added")
    func suspendAndStopDropOwnTargets() {
        let other = PlaybackViewModel()
        other.setupRemoteCommandCenter()
        let vm = PlaybackViewModel()

        vm.setupRemoteCommandCenter()
        vm.suspend()
        #expect(vm.remoteCommandTargets.isEmpty)

        vm.setupRemoteCommandCenter()
        vm.stop()
        #expect(vm.remoteCommandTargets.isEmpty)
        #expect(other.remoteCommandTargets.count == 8)
        other.removeOwnRemoteCommandTargets()
    }

    @Test("A player view model is built once, however often its view is re-created")
    func holderBuildsOnce() {
        let holder = PlaybackViewModelHolder()
        let api = InnerTubeAPI()

        #expect(holder.viewModel(api: api) === holder.viewModel(api: api))
    }
}
