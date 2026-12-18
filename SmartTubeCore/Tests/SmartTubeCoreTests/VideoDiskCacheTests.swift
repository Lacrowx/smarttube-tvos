import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - VideoDiskCacheTests
//
// Tests for VideoDiskCache:
//  - Store/load round-trip for each disk-eligible data type
//  - Path sanitisation prevents path traversal
//  - LRU eviction removes oldest files when size exceeds the limit

@Suite("Video Disk Cache")
final class VideoDiskCacheTests {

    /// A directory of this test's own, removed when the test ends.
    private let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("st-disk-cache-test-\(UUID().uuidString)", isDirectory: true)

    deinit { try? FileManager.default.removeItem(at: dir) }

    private func makeTempCache() -> VideoDiskCache {
        VideoDiskCache(cacheDir: dir)
    }

    // MARK: - Round-trip tests

    @Test("NextInfo round-trips through disk")
    func nextInfoRoundTrip() {
        let cache = makeTempCache()
        let original = NextInfo(
            relatedVideos: [Video(id: "vid1", title: "T", channelTitle: "C", thumbnailURL: nil)],
            likeStatus: .like,
            chapters: []
        )
        cache.store(original, videoId: "abc123", dataType: "nextInfo")
        cache.waitForWrites()
        let loaded = cache.load(NextInfo.self, videoId: "abc123", dataType: "nextInfo")
        #expect(loaded != nil)
        #expect(loaded?.relatedVideos.count == 1)
        #expect(loaded?.relatedVideos.first?.id == "vid1")
        #expect(loaded?.likeStatus == .like)
    }

    @Test("Chapters an earlier version saved twice come back once")
    func doubledChaptersComeBackOnce() async {
        let disk = makeTempCache()
        let chapters = [("Intro", 0.0), ("Intro", 0.0), ("Quiz", 90.0), ("Quiz", 90.0), ("Quiz", 300.0)]
            .map { Chapter(title: $0.0, startTime: $0.1) }
        disk.store(
            NextInfo(relatedVideos: [], likeStatus: .none, chapters: chapters), videoId: "v1", dataType: "nextInfo")
        disk.waitForWrites()

        let cached = await VideoPreloadCache(disk: disk, monitorsNetworkPath: false).consume(videoId: "v1")

        #expect(cached.nextInfo?.chapters.map(\.startTime) == [0, 90, 300])
    }

    @Test("SponsorSegments round-trip through disk")
    func sponsorSegmentsRoundTrip() {
        let cache = makeTempCache()
        let segments = [SponsorSegment(start: 1.0, end: 5.0, category: .sponsor)]
        cache.store(segments, videoId: "seg1", dataType: "sponsorSegments")
        cache.waitForWrites()
        let loaded = cache.load([SponsorSegment].self, videoId: "seg1", dataType: "sponsorSegments")
        #expect(loaded?.count == 1)
        #expect(loaded?.first?.start == 1.0)
        #expect(loaded?.first?.category == .sponsor)
    }

    @Test("EndCards round-trip through disk")
    func endCardsRoundTrip() {
        let cache = makeTempCache()
        let card = EndCard(
            id: "card1", style: .video, videoId: "v1",
            title: "Next Up", thumbnailURL: nil,
            left: 10, top: 20, width: 30, aspectRatio: 1.778,
            startMs: 50000, endMs: 60000
        )
        cache.store([card], videoId: "endcards1", dataType: "endCards")
        cache.waitForWrites()
        let loaded = cache.load([EndCard].self, videoId: "endcards1", dataType: "endCards")
        #expect(loaded?.count == 1)
        #expect(loaded?.first?.id == "card1")
        #expect(loaded?.first?.style == .video)
    }

    @Test("DeArrowBranding round-trips through disk")
    func deArrowBrandingRoundTrip() {
        let cache = makeTempCache()
        let branding = DeArrowService.BrandingInfo(title: "Better Title", thumbnailTimestamp: 42.5)
        cache.store(branding, videoId: "dearrow1", dataType: "deArrowBranding")
        cache.waitForWrites()
        let loaded = cache.load(DeArrowService.BrandingInfo.self, videoId: "dearrow1", dataType: "deArrowBranding")
        #expect(loaded?.title == "Better Title")
        #expect(loaded?.thumbnailTimestamp == 42.5)
    }

    // MARK: - Path sanitisation

    @Test("fileURL sanitises path traversal attempts in videoId")
    func pathSanitisation() {
        let cache = makeTempCache()
        let url = cache.fileURL(videoId: "../../etc/passwd", dataType: "nextInfo")
        let filename = url.lastPathComponent
        #expect(!filename.contains("/"))
        #expect(!filename.contains(".."))
        #expect(filename.hasSuffix("-nextInfo.json"))
    }

    @Test("fileURL for normal videoId produces expected filename")
    func fileURLNormalVideoId() {
        let cache = makeTempCache()
        let url = cache.fileURL(videoId: "dQw4w9WgXcQ", dataType: "nextInfo")
        #expect(url.lastPathComponent == "dQw4w9WgXcQ-nextInfo.json")
        #expect(url.deletingLastPathComponent() == cache.cacheDir)
    }

    // MARK: - In-memory eviction skip (energy report fix)
    //
    // Eviction scans the whole cache directory, so it is skipped until estimatedBytes passes 90% of maxBytes.

    @Test("evictIfNeeded skips filesystem scan when well under the size limit")
    func evictSkipsWhenUnderLimit() {
        let cache = makeTempCache()
        cache.store(
            [SponsorSegment(start: 0, end: 1, category: .sponsor)],
            videoId: "skip-test", dataType: "sponsorSegments")
        // A tiny write must not trigger the directory scan; the file stays present.
        cache.waitForWrites()
        let url = cache.fileURL(videoId: "skip-test", dataType: "sponsorSegments")
        #expect(
            FileManager.default.fileExists(atPath: url.path),
            "File should exist — evictIfNeeded should have skipped when well under limit")
    }

    @Test("Eviction trims the cache to maxBytes once over the limit")
    func evictionFiringWhenOverLimit() throws {
        let cache = makeTempCache()
        let limit = VideoDiskCache.maxBytes
        let bigChunk = String(repeating: "x", count: 1024 * 1024)
        for i in 0..<22 {  // past the 20 MB cap, so eviction runs
            cache.store(bigChunk, videoId: "big-\(i)", dataType: "chunk")
        }
        cache.waitForWrites()
        let fm = FileManager.default
        let files = try fm.contentsOfDirectory(at: cache.cacheDir, includingPropertiesForKeys: [.fileSizeKey])
        let totalSize = files.compactMap {
            (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        }.reduce(0, +)
        #expect(totalSize <= limit, "Total size \(totalSize) should be ≤ \(limit) after eviction")
    }

    @Test("a cache left over the limit by earlier launches is trimmed well below it when it opens")
    func earlierLaunchesCountTowardsTheLimit() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let chunk = Data(repeating: 0x78, count: 1024 * 1024)
        for index in 0..<22 {
            try chunk.write(to: dir.appendingPathComponent("old-\(index)-chunk.json"))
        }

        let cache = VideoDiskCache(cacheDir: dir)

        // Well below: trimmed just under the limit, every later write would scan the directory.
        #expect(cache.currentEstimate() <= VideoDiskCache.evictionTarget)
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])
        let total = files.compactMap { (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize }.reduce(0, +)
        #expect(total <= VideoDiskCache.evictionTarget)
    }

    // MARK: - Miss returns nil

    @Test("Missing file returns nil")
    func missingFileReturnsNil() {
        let cache = makeTempCache()
        let result = cache.load(NextInfo.self, videoId: "no-such-video", dataType: "nextInfo")
        #expect(result == nil)
    }
}

extension VideoDiskCache {
    /// Returns once every write queued so far has landed (the queue is serial).
    func waitForWrites() { _ = currentEstimate() }
}
