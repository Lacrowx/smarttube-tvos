import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - VideoPreloadCacheTTLTests
//
// CacheEntry.isExpired reflects whether the entry is within its TTL window; consume reports
// fresh and missing entries; a prefetch keeps tracking URLs only when signed out.

@Suite("Video Preload Cache TTL")
struct VideoPreloadCacheTTLTests {

    // MARK: - CacheEntry.isExpired logic

    @Test("Fresh entry stored just now is not expired")
    func freshEntryIsNotExpired() {
        let entry = VideoPreloadCache.CacheEntry(value: 1, storedAt: Date(), ttl: 3600)
        #expect(!entry.isExpired)
    }

    @Test("Entry stored longer ago than its TTL is expired")
    func expiredEntryIsExpired() {
        let twoHoursAgo = Date(timeIntervalSinceNow: -7200)
        let entry = VideoPreloadCache.CacheEntry(value: 1, storedAt: twoHoursAgo, ttl: 3600)
        #expect(entry.isExpired)
    }

    @Test("Entry stored 1 s past TTL is expired")
    func entryAtExactTTLBoundaryIsExpired() {
        // Production code: elapsed > ttl. One second past TTL → definitely expired.
        let oneSecondPast = Date(timeIntervalSinceNow: -3601)
        let entry = VideoPreloadCache.CacheEntry(value: 1, storedAt: oneSecondPast, ttl: 3600)
        #expect(entry.isExpired)
    }

    @Test("Entry stored just under the TTL is not expired")
    func entryJustUnderTTLIsNotExpired() {
        // 1 second less than the TTL — should still be fresh
        let nearlyExpired = Date(timeIntervalSinceNow: -3599)
        let entry = VideoPreloadCache.CacheEntry(value: 1, storedAt: nearlyExpired, ttl: 3600)
        #expect(!entry.isExpired)
    }

    @Test("Short TTL of 5 minutes expires after 6 minutes")
    func shortTTLExpiresCorrectly() {
        let sixMinutesAgo = Date(timeIntervalSinceNow: -360)
        let entry = VideoPreloadCache.CacheEntry(value: "data", storedAt: sixMinutesAgo, ttl: 300)
        #expect(entry.isExpired)
    }

    // MARK: - Stale-While-Revalidate (SWR)

    @Test("Fresh nextInfo returns non-nil with empty staleFields")
    func freshNextInfoHasEmptyStaleFields() async {
        let cache = scratchPreloadCache()
        let videoId = "swr-fresh-\(Int.random(in: 0..<Int.max))"
        let nextInfo = NextInfo(relatedVideos: [], likeStatus: .none, chapters: [])
        await cache.store(nextInfo: nextInfo, for: videoId)
        let cached = await cache.consume(videoId: videoId)
        #expect(cached.nextInfo != nil)
        #expect(!cached.staleFields.contains(.nextInfo))
    }

    @Test("Absent nextInfo returns nil with empty staleFields")
    func absentNextInfoHasEmptyStaleFields() async {
        let cache = scratchPreloadCache()
        let videoId = "swr-miss-\(Int.random(in: 0..<Int.max))"
        let cached = await cache.consume(videoId: videoId)
        #expect(cached.nextInfo == nil)
        #expect(!cached.staleFields.contains(.nextInfo))
    }

    @Test("staleFields is empty for a fully-fresh consume result")
    func fullyFreshConsumeHasEmptyStaleFields() async {
        let cache = scratchPreloadCache()
        let videoId = "swr-all-fresh-\(Int.random(in: 0..<Int.max))"
        let video = Video(id: videoId, title: "T", channelTitle: "C", thumbnailURL: nil)
        let info = PlayerInfo(
            video: video,
            formats: [],
            hlsURL: URL(string: "https://example.com/hls.m3u8"),
            dashURL: nil, captionTracks: [], trackingURLs: nil, endCards: []
        )
        let nextInfo = NextInfo(relatedVideos: [], likeStatus: .none, chapters: [])
        await cache.store(playerInfo: info, for: videoId)
        await cache.store(nextInfo: nextInfo, for: videoId)
        let cached = await cache.consume(videoId: videoId)
        // Both entries were just stored — nothing should be stale
        #expect(cached.staleFields.isEmpty)
        #expect(cached.playerInfo != nil)
        #expect(cached.nextInfo != nil)
    }

    // MARK: - Prefetched tracking URLs

    private static func playerInfo(tracking: PlaybackTrackingURLs?) -> PlayerInfo {
        PlayerInfo(
            video: Video(id: "v", title: "t", channelTitle: "c"), formats: [], hlsURL: nil, dashURL: nil,
            captionTracks: [], trackingURLs: tracking, endCards: [])
    }

    private static let signedOutTracking = PlaybackTrackingURLs(
        playbackURL: URL(string: "https://s.youtube.com/api/stats/playback?ei=E&vm=V&of=O")!,
        watchtimeURL: URL(string: "https://s.youtube.com/api/stats/watchtime?ei=E&vm=V&of=O")!)

    @Test("signed in, a prefetch caches no tracking URLs from the signed-out player response")
    func signedInPrefetchCachesNoTracking() {
        let info = Self.playerInfo(tracking: Self.signedOutTracking)
        #expect(VideoPreloadCache.prefetchedTrackingURLs(from: info, signedIn: true) == nil)
    }

    @Test("signed out, a prefetch keeps the player response's tracking URLs")
    func signedOutPrefetchKeepsTracking() {
        let info = Self.playerInfo(tracking: Self.signedOutTracking)
        #expect(VideoPreloadCache.prefetchedTrackingURLs(from: info, signedIn: false) != nil)
    }
}
