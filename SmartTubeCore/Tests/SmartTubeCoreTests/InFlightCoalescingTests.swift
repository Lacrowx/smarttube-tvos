import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - InFlightCoalescingTests

@Suite("In-flight Coalescing")
struct InFlightCoalescingTests {

    @Test("inFlightPlayerFetch returns nil when no fetch is running")
    func inFlightIsNilWhenIdle() async {
        let task = await scratchPreloadCache().inFlightPlayerFetch(videoId: "coalesce-idle")
        #expect(task == nil)
    }
}
