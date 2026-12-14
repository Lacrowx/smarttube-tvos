import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - PrefetchSponsorCachingTests
//
// A failed SponsorBlock or DeArrow lookup (network error, 429, 5xx) must not be cached by a
// prefetch, in memory or on disk: one hiccup would turn skipping off for the video for hours.
// "Nothing for this video" (404) is an answer and is cached.

private final class PrefetchStubURLProtocol: URLProtocol, @unchecked Sendable {
    /// Status per URL substring; anything unmatched (YouTube) answers 500.
    nonisolated(unsafe) static var statuses: [String: Int] = [:]

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let status = Self.statuses.first { url.absoluteString.contains($0.key) }?.value ?? 500
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("Prefetch: SponsorBlock/DeArrow failures are not cached", .serialized)
struct PrefetchSponsorCachingTests {

    private let videoId = "prefetchVid"

    private func makeCache(disk: VideoDiskCache) -> VideoPreloadCache {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PrefetchStubURLProtocol.self]
        let session = URLSession(configuration: config)
        return VideoPreloadCache(
            api: InnerTubeAPI(authToken: nil, session: session),
            sponsorBlock: SponsorBlockService(session: session),
            deArrow: DeArrowService(session: session),
            disk: disk,
            monitorsNetworkPath: false
        )
    }

    /// A disk cache in its own folder; the test removes the folder when it ends.
    private func makeDisk() -> (VideoDiskCache, folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (VideoDiskCache(cacheDir: folder), folder)
    }

    private func prefetch(_ cache: VideoPreloadCache) async {
        await cache.prefetch(
            videoId: videoId, sponsorCategories: [.sponsor], authToken: nil, deArrowEnabled: true,
            priority: .immediate)
        await cache.prefetchTask(for: videoId)?.value
    }

    @Test("a failed lookup is cached neither in memory nor on disk", arguments: [429, 500, 503])
    func failureNotCached(status: Int) async {
        PrefetchStubURLProtocol.statuses = ["skipSegments": status, "branding": status]
        let (disk, folder) = makeDisk()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = makeCache(disk: disk)

        await prefetch(cache)

        let cached = await cache.consume(videoId: videoId)
        #expect(cached.sponsorSegments == nil)
        #expect(cached.deArrowBranding == nil)
        _ = disk.currentEstimate()  // waits for queued disk writes
        #expect(disk.load([SponsorSegment].self, videoId: videoId, dataType: "sponsorSegments") == nil)
        #expect(disk.load(DeArrowService.BrandingInfo.self, videoId: videoId, dataType: "deArrowBranding") == nil)
    }

    @Test("a 404 (nothing for this video) is cached as empty")
    func noDataCached() async {
        PrefetchStubURLProtocol.statuses = ["skipSegments": 404, "branding": 404]
        let (disk, folder) = makeDisk()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = makeCache(disk: disk)

        await prefetch(cache)

        let cached = await cache.consume(videoId: videoId)
        #expect(cached.sponsorSegments == [])
        #expect(cached.deArrowBranding != nil)
        #expect(cached.deArrowBranding?.title == nil)
        _ = disk.currentEstimate()
        #expect(disk.load([SponsorSegment].self, videoId: videoId, dataType: "sponsorSegments") == [])
    }
}
