import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Quality change pending flag")
@MainActor
struct QualityChangePendingTests {
    @Test("A quality switch that fails for good ends the quality change")
    func failedSwitchClearsFlag() async {
        let vm = PlaybackViewModel()
        vm.isQualityChangePending = true
        let timeout = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)

        await vm.qualityItemDidFail(error: timeout, quality: .auto, hasAppliedH264Cap: false)

        #expect(!vm.isQualityChangePending)
        #expect(vm.error != nil)
    }

    @Test("A refused quality switch with no video to reload ends the quality change")
    func refusedSwitchWithoutVideoClearsFlag() async {
        let vm = PlaybackViewModel()
        vm.isQualityChangePending = true
        let refused = NSError(domain: NSURLErrorDomain, code: NSURLErrorNoPermissionsToReadFile)

        await vm.qualityItemDidFail(error: refused, quality: .auto, hasAppliedH264Cap: false)

        #expect(!vm.isQualityChangePending)
    }
}

@Suite("Position hold of a reload")
@MainActor
struct PositionHoldTests {
    @Test("A cancelled reload ending late leaves its successor's hold in place")
    func cancelledReloadKeepsSuccessorsHold() {
        let vm = PlaybackViewModel()
        let cancelled = vm.beginPositionHold()
        let successor = vm.beginPositionHold()

        vm.endPositionHold(cancelled)
        #expect(vm.isQualityChangePending)
        vm.endPositionHold(successor)
        #expect(!vm.isQualityChangePending)
    }

    @Test("A reload ending after a quality change began leaves that change pending")
    func reloadKeepsLaterQualityChange() {
        let vm = PlaybackViewModel()
        let hold = vm.beginPositionHold()
        vm.isQualityChangePending = true

        vm.endPositionHold(hold)
        #expect(vm.isQualityChangePending)
    }
}
