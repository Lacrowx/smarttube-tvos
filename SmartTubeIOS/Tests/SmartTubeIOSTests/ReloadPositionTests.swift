import Foundation
import Testing

@testable import SmartTubeIOSCore

@Suite("Reload in place")
struct ReloadPositionTests {

    @Test func resumesWhereThePlayerStopped() {
        #expect(ReloadPosition.resume(current: 754.5, pending: nil, isLive: false) == 754.5)
    }

    @Test func currentPositionWinsOverAnOlderPendingOne() {
        #expect(ReloadPosition.resume(current: 300, pending: 120, isLive: false) == 300)
    }

    @Test func keepsThePendingPositionWhenTheFirstItemFailedBeforePlaying() {
        #expect(ReloadPosition.resume(current: 0, pending: 120, isLive: false) == 120)
    }

    @Test func startsFromTheTopWhenNothingPlayedYet() {
        #expect(ReloadPosition.resume(current: 0.4, pending: nil, isLive: false) == nil)
        #expect(ReloadPosition.resume(current: .nan, pending: nil, isLive: false) == nil)
    }

    @Test func liveStreamsRestartAtTheLiveEdge() {
        #expect(ReloadPosition.resume(current: 5000, pending: nil, isLive: true) == nil)
    }
}
