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
