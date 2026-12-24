import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Throughput drop detector")
struct ThroughputDropDetectorTests {
    private final class Feed {
        var detector = ThroughputDropDetector()
        var bytes: Int64 = 0
        var seconds = 0.0

        /// One 5 s reading at `mbit`, downloading for `active` of them, while playing `playing` Mbit/s.
        func add(_ mbit: Double, active: Double, playing: Double) -> Bool {
            bytes += Int64(mbit * 1_000_000 / 8 * active)
            seconds += active
            return detector.isStuckSlow(
                after: .init(bytes: bytes, transferSeconds: seconds, playingBitrate: playing * 1_000_000))
        }
    }

    @Test("A 4K stream that falls from 200 to 2 Mbit/s and stays there is stuck")
    func detectsTheDrop() {
        let feed = Feed()
        for _ in 0..<6 { #expect(!feed.add(200, active: 0.5, playing: 19)) }
        for _ in 0..<3 { #expect(!feed.add(2, active: 5, playing: 19)) }
        #expect(feed.add(2, active: 5, playing: 19))
    }

    @Test("Still stuck after the player has switched down to 480p")
    func detectsAfterTheSwitchDown() {
        let feed = Feed()
        #expect(!feed.add(200, active: 0.5, playing: 19))
        var results: [Bool] = []
        for _ in 0..<4 { results.append(feed.add(1.8, active: 2, playing: 1.2)) }
        #expect(results == [false, false, false, true])
    }

    @Test("Once stuck, it takes as many slow readings again to say that nothing helped")
    func startsOver() {
        let feed = Feed()
        #expect(!feed.add(200, active: 0.5, playing: 19))
        let results = (0..<8).map { _ in feed.add(2, active: 5, playing: 19) }
        #expect(results == [false, false, false, true, false, false, false, true])
    }

    @Test("A slower connection that still carries the stream is fine")
    func ignoresFastEnough() {
        let feed = Feed()
        #expect(!feed.add(500, active: 0.2, playing: 19))
        for _ in 0..<20 { #expect(!feed.add(77, active: 1.3, playing: 19)) }
    }

    @Test("A connection that was never fast isn't a drop")
    func ignoresSlowInternet() {
        let feed = Feed()
        for _ in 0..<20 { #expect(!feed.add(6, active: 5, playing: 19)) }
    }

    @Test("A short dip doesn't count, and recovering starts over")
    func ignoresDips() {
        let feed = Feed()
        #expect(!feed.add(200, active: 0.5, playing: 19))
        for _ in 0..<3 {
            for _ in 0..<3 { #expect(!feed.add(2, active: 5, playing: 19)) }
            #expect(!feed.add(200, active: 0.5, playing: 19))
        }
    }

    @Test("Readings without a download (full buffer) say nothing")
    func ignoresIdle() {
        let feed = Feed()
        #expect(!feed.add(200, active: 0.5, playing: 19))
        for _ in 0..<20 { #expect(!feed.add(0, active: 0, playing: 19)) }
        for _ in 0..<3 { #expect(!feed.add(2, active: 5, playing: 19)) }
        #expect(!feed.add(0, active: 0, playing: 19))
        #expect(feed.add(2, active: 5, playing: 19))
    }
}
