import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - WatchtimeTrackerOverlapTests
//
// Checkpoints overlap in practice: the players' time observers, and pause() followed by saveProgress() on close.
// The segment state must update before the network awaits, or overlapping calls re-send the same watched
// interval and, near the end, the final ping more than once.

private final class StatsCountingURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var urls: [URL] = []

    static func reset() { lock.withLock { urls = [] } }
    static func watchtimePings() -> [URL] {
        lock.withLock { urls.filter { $0.path.hasSuffix("/api/stats/watchtime") } }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if let url = request.url { Self.lock.withLock { Self.urls.append(url) } }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
@Suite("WatchtimeTracker overlapping checkpoints", .serialized)
struct WatchtimeTrackerOverlapTests {

    private func makeTracker(videoId: String = "overlapvid-\(UUID().uuidString)") -> WatchtimeTracker {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StatsCountingURLProtocol.self]
        let api = InnerTubeAPI(authToken: "fake-token", session: URLSession(configuration: config))
        let tracker = WatchtimeTracker(api: api)
        _ = tracker.transition(to: videoId, cpn: "cpn", flushPosition: 0, flushDuration: 0)
        let bound = URL(string: "https://s.youtube.com/api/stats/watchtime?ei=E&vm=V&of=O")!
        tracker.setTrackingURLs(PlaybackTrackingURLs(playbackURL: bound, watchtimeURL: bound))
        return tracker
    }

    private func finalFlags(_ urls: [URL]) -> [Bool] {
        urls.map { url in
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .contains { $0.name == "final" && $0.value == "1" } ?? false
        }
    }

    @Test("two overlapping checkpoints at the same position send one watchtime ping")
    func overlappingCheckpointsDoNotDuplicate() async {
        StatsCountingURLProtocol.reset()
        let tracker = makeTracker()
        await tracker.checkpoint(position: 10, duration: 1000)  // opens the record: [0, 10]
        let afterFirst = StatsCountingURLProtocol.watchtimePings().count

        async let a: Void = tracker.checkpoint(position: 20, duration: 1000)
        async let b: Void = tracker.checkpoint(position: 20, duration: 1000)
        _ = await (a, b)

        #expect(StatsCountingURLProtocol.watchtimePings().count - afterFirst == 1)
    }

    @Test("two overlapping near-end checkpoints send the final ping once")
    func overlappingFinalCheckpointsSendFinalOnce() async {
        StatsCountingURLProtocol.reset()
        let tracker = makeTracker()
        await tracker.checkpoint(position: 10, duration: 1000)

        async let a: Void = tracker.checkpoint(position: 990, duration: 1000)
        async let b: Void = tracker.checkpoint(position: 991, duration: 1000)
        _ = await (a, b)

        #expect(finalFlags(StatsCountingURLProtocol.watchtimePings()).filter { $0 }.count == 1)
    }

    @Test("sequential checkpoints still report each new interval")
    func sequentialCheckpointsStillReport() async {
        StatsCountingURLProtocol.reset()
        let tracker = makeTracker()
        await tracker.checkpoint(position: 10, duration: 1000)
        await tracker.checkpoint(position: 40, duration: 1000)
        await tracker.checkpoint(position: 70, duration: 1000)
        #expect(StatsCountingURLProtocol.watchtimePings().count == 3)
    }

    private func intervals(_ urls: [URL]) -> [String] {
        urls.map { url in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let st = items.first { $0.name == "st" }?.value ?? "?"
            let et = items.first { $0.name == "et" }?.value ?? "?"
            return "\(st)-\(et)"
        }
    }

    @Test("a backwards seek saves the new position")
    func backwardsSeekSavesPosition() async {
        StatsCountingURLProtocol.reset()
        let id = "seekback-\(UUID().uuidString)"
        let tracker = makeTracker(videoId: id)
        await tracker.checkpoint(position: 2400, duration: 4000)
        await tracker.checkpoint(position: 600, duration: 4000)
        #expect(await VideoStateStore.shared.state(for: id)?.position == 600)
    }

    @Test("after a backwards seek the rewatched interval is reported")
    func backwardsSeekReportsRewatchedInterval() async {
        StatsCountingURLProtocol.reset()
        let tracker = makeTracker()
        await tracker.checkpoint(position: 2400, duration: 4000)
        await tracker.checkpoint(position: 600, duration: 4000)
        await tracker.checkpoint(position: 900, duration: 4000)
        #expect(intervals(StatsCountingURLProtocol.watchtimePings()).last == "600.000-900.000")
    }

    @Test("going back after the final report keeps reporting and saving")
    func backFromTheEndKeepsTracking() async {
        StatsCountingURLProtocol.reset()
        let id = "backfromend-\(UUID().uuidString)"
        let tracker = makeTracker(videoId: id)
        await tracker.checkpoint(position: 10, duration: 7200)
        await tracker.checkpoint(position: 7000, duration: 7200)  // final
        await tracker.checkpoint(position: 40, duration: 7200)
        await tracker.checkpoint(position: 70, duration: 7200)
        #expect(intervals(StatsCountingURLProtocol.watchtimePings()).last == "40.000-70.000")
        #expect(await VideoStateStore.shared.state(for: id)?.position == 70)
    }

    @Test("a video left before it started keeps its saved position")
    func leavingBeforeTheStartKeepsThePosition() async {
        let id = "leftearly-\(UUID().uuidString)"
        await VideoStateStore.shared.save(videoId: id, position: 300, duration: 1000)
        let tracker = makeTracker(videoId: id)

        await tracker.checkpointOnLeaving(position: 0, duration: 1000).value
        await tracker.transition(to: "next", cpn: "cpn2", flushPosition: 0, flushDuration: 1000)()

        #expect(await VideoStateStore.shared.state(for: id)?.position == 300)
    }

    @Test("a video left in the same moment another one loads doesn't pass its position on")
    func leavingForAnotherVideo() async {
        StatsCountingURLProtocol.reset()
        let next = "next-\(UUID().uuidString)"
        let tracker = makeTracker()

        let leaving = tracker.checkpointOnLeaving(position: 300, duration: 1000)
        tracker.transition(to: next, cpn: "cpn2", flushPosition: 0, flushDuration: 0)
        await leaving.value

        #expect(await VideoStateStore.shared.state(for: next) == nil)
        #expect(StatsCountingURLProtocol.watchtimePings().isEmpty)
    }

    @Test("a seek back before the next video reports a segment that ends after it starts")
    func transitionAfterSeekBackClampsTheStart() async {
        StatsCountingURLProtocol.reset()
        let tracker = makeTracker()
        await tracker.checkpoint(position: 2400, duration: 4000)
        let flush = tracker.transition(to: "next", cpn: "cpn2", flushPosition: 600, flushDuration: 4000)
        await flush()
        #expect(intervals(StatsCountingURLProtocol.watchtimePings()).last == "600.000-600.000")
    }
}
