import Foundation
import Testing

@testable import SmartTubeCore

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

@Suite("Going back in a live stream")
struct LiveRewindTests {

    private func rewind(_ positions: [(TimeInterval, edge: TimeInterval)]) -> LiveRewind {
        var rewind = LiveRewind()
        for (position, edge) in positions { rewind.playbackReached(position, liveEdge: edge) }
        return rewind
    }

    @Test func goingBackCounts() {
        #expect(rewind([(3590, 3600), (2400, 3600), (2400.5, 3605)]).isActive)
    }

    @Test func aShortSkipBackCountsWhileTheEdgeMovesOn() {
        #expect(rewind([(3590, 3600), (3580, 3600), (3580.5, 3611)]).isActive)
    }

    @Test func returningToLiveEndsIt() {
        #expect(!rewind([(3590, 3600), (2400, 3600), (3595, 3605)]).isActive)
    }

    @Test func skippingAheadInThePastKeepsIt() {
        #expect(rewind([(3590, 3600), (2400, 3600), (2430, 3600)]).isActive)
    }

    @Test func fallingBehindIsNoRewind() {
        #expect(!rewind([(3590, 3600), (3590.5, 3700)]).isActive)
    }

    @Test func anotherStreamsPositionsDoNotCount() {
        var rewind = rewind([(3590, 3600)])
        rewind.streamChanged()
        rewind.playbackReached(100, liveEdge: 200)
        #expect(!rewind.isActive)
    }

    @Test func aReloadInThePastKeepsIt() {
        var rewind = rewind([(3590, 3600), (2400, 3600)])
        rewind.streamChanged()
        rewind.playbackReached(0, liveEdge: 3600)
        rewind.playbackReached(2400, liveEdge: 3600)
        #expect(rewind.isActive)
    }
}
