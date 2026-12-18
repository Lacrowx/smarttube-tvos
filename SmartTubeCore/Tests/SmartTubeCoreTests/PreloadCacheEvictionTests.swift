import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - PreloadCacheEvictionTests
//
// An account change evicts the preload cache. A prefetch that was running for the previous
// account must not write its answers back afterwards.

/// Holds every request until `release()`; from then on fails each one at once.
private final class HoldingURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var held: [HoldingURLProtocol] = []
    nonisolated(unsafe) private static var released = false

    static var heldCount: Int { lock.withLock { held.count } }

    static func release() {
        let waiting = lock.withLock {
            released = true
            defer { held = [] }
            return held
        }
        waiting.forEach { $0.fail() }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let holds = Self.lock.withLock {
            if !Self.released { Self.held.append(self) }
            return !Self.released
        }
        if !holds { fail() }
    }

    private func fail() { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) }

    override func stopLoading() {}
}

@Suite("VideoPreloadCache eviction on an account change")
struct PreloadCacheEvictionTests {

    @Test("a prefetch running during the eviction stores nothing afterwards")
    func prefetchDuringEvictionIsDropped() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [HoldingURLProtocol.self]
        let session = URLSession(configuration: config)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = VideoPreloadCache(
            api: InnerTubeAPI(authToken: nil, session: session),
            sponsorBlock: SponsorBlockService(session: session),
            deArrow: DeArrowService(session: session),
            disk: VideoDiskCache(cacheDir: folder),
            monitorsNetworkPath: false
        )

        // No SponsorBlock categories: the lookup answers [] at once, which a finished prefetch stores.
        await cache.prefetch(
            videoId: "evictVid", sponsorCategories: [], authToken: "account-a", deArrowEnabled: false,
            priority: .immediate)
        let prefetch = await cache.prefetchTask(for: "evictVid")
        await waitForTasks(until: { HoldingURLProtocol.heldCount > 0 })

        await cache.evictAuthSensitiveData()
        HoldingURLProtocol.release()
        await prefetch?.value

        #expect(await cache.consume(videoId: "evictVid").sponsorSegments == nil)
    }
}

@Suite("VideoPreloadCache size limit")
struct PreloadCacheSizeLimitTests {

    @Test("looking up videos that aren't cached keeps the ones that are")
    func missesEvictNothing() async {
        let cache = scratchPreloadCache()
        let info = PlayerInfo(
            video: Video(id: "kept", title: "Kept", channelTitle: "Channel"), formats: [], hlsURL: nil, dashURL: nil,
            captionTracks: [], trackingURLs: nil, endCards: [])
        await cache.store(playerInfo: info, for: "kept")

        for index in 0..<40 { _ = await cache.consume(videoId: "miss-\(index)") }

        #expect(await cache.consume(videoId: "kept").playerInfo != nil)
    }
}
