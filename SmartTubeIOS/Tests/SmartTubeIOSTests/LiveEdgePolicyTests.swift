import Foundation
import Testing

@testable import SmartTubeIOSCore

@Suite("Keep up with live")
struct LiveEdgePolicyTests {

    @Test func noCatchUpWhileCloseToTheEdge() {
        #expect(LiveEdgePolicy.catchUpTarget(position: 100, liveEdge: 120, sinceLastCatchUp: nil) == nil)
    }

    @Test func catchUpLandsShortOfTheEdge() {
        #expect(LiveEdgePolicy.catchUpTarget(position: 100, liveEdge: 200, sinceLastCatchUp: nil) == 190)
    }

    @Test func waitsBetweenCatchUps() {
        #expect(LiveEdgePolicy.catchUpTarget(position: 100, liveEdge: 200, sinceLastCatchUp: 10) == nil)
        #expect(LiveEdgePolicy.catchUpTarget(position: 100, liveEdge: 200, sinceLastCatchUp: 61) == 190)
    }

    @Test func ignoresInvalidTimes() {
        #expect(LiveEdgePolicy.catchUpTarget(position: .nan, liveEdge: 200, sinceLastCatchUp: nil) == nil)
        #expect(LiveEdgePolicy.catchUpTarget(position: 100, liveEdge: .infinity, sinceLastCatchUp: nil) == nil)
    }

    @Test func settingIsOffByDefault() {
        #expect(AppSettings().keepUpWithLive == false)
    }
}
