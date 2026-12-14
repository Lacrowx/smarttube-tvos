import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - ProgressiveLoadPhase2Tests
//
// The data contracts the second loading phase of loadAsync depends on: the cached fields default to nil
// and each of nextInfo, endCards, sponsorSegments and trackingURLs is cacheable on its own.

@Suite("Progressive loadAsync (Phase E)")
struct ProgressiveLoadPhase2Tests {

    // MARK: - CachedVideoData field independence

    @Test("CachedVideoData nextInfo defaults to nil")
    func cachedVideoDataNextInfoDefault() async {
        let cache = scratchPreloadCache()
        let cached = await cache.consume(videoId: "phase2-test")
        #expect(cached.nextInfo == nil)
    }

    @Test("CachedVideoData endCards defaults to nil")
    func cachedVideoDataEndCardsDefault() async {
        let cache = scratchPreloadCache()
        let cached = await cache.consume(videoId: "phase2-test")
        #expect(cached.endCards == nil)
    }

    @Test("CachedVideoData sponsorSegments defaults to nil")
    func cachedVideoDataSponsorDefault() async {
        let cache = scratchPreloadCache()
        let cached = await cache.consume(videoId: "phase2-test")
        #expect(cached.sponsorSegments == nil)
    }

    @Test("CachedVideoData trackingURLs defaults to nil (double-optional)")
    func cachedVideoDataTrackingDefault() async {
        let cache = scratchPreloadCache()
        let cached = await cache.consume(videoId: "phase2-test")
        // trackingURLs is PlaybackTrackingURLs?? — outer nil means not yet prefetched
        #expect(cached.trackingURLs == nil)
    }

    @Test("CachedVideoData playerInfo defaults to nil")
    func cachedVideoDataPlayerInfoDefault() async {
        let cache = scratchPreloadCache()
        let cached = await cache.consume(videoId: "phase2-test")
        #expect(cached.playerInfo == nil)
    }

    // MARK: - Phase 2 field identifiability

    @Test("Cached playerInfo does not imply cached nextInfo (Phase 2 still needed)")
    func playerInfoCachedButNextInfoNot() async {
        let cache = scratchPreloadCache()
        let videoId = "phase2-independent-\(Int.random(in: 0..<Int.max))"
        let video = Video(id: videoId, title: "T", channelTitle: "C", thumbnailURL: nil)
        let info = PlayerInfo(
            video: video,
            formats: [],
            hlsURL: URL(string: "https://example.com/hls.m3u8"),
            dashURL: nil,
            captionTracks: [],
            trackingURLs: nil,
            endCards: []
        )
        await cache.store(playerInfo: info, for: videoId)

        let cached = await cache.consume(videoId: videoId)
        #expect(cached.playerInfo != nil)
        #expect(cached.nextInfo == nil)
        #expect(cached.endCards == nil)
        #expect(cached.sponsorSegments == nil)
    }

    @Test("Storing nextInfo does not affect endCards cache status")
    func nextInfoDoesNotAffectEndCards() async {
        let cache = scratchPreloadCache()
        let videoId = "phase2-next-\(Int.random(in: 0..<Int.max))"
        let nextInfo = NextInfo(relatedVideos: [], likeStatus: .none, chapters: [])
        await cache.store(nextInfo: nextInfo, for: videoId)

        let cached = await cache.consume(videoId: videoId)
        #expect(cached.nextInfo != nil)
        #expect(cached.endCards == nil)
    }
}
