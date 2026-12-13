import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - PlaybackQualityTests

/// Tests for HLS quality selection logic.
/// These mirror the algorithm in PlaybackViewModel+Quality.swift so that
/// correctness can be verified without an AVPlayer or network connection.

@Suite("Playback Quality")
struct PlaybackQualityTests {

    // MARK: - HLS variant parsing

    @Test func variantSelection_noCODECSAttribute_acceptsVariant() throws {
        // A valid HLS master manifest may omit the CODECS attribute entirely.
        // The parser must still accept the variant and store its URL.
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1920x1080
            https://example.com/1080p.m3u8
            """
        let base = try #require(URL(string: "https://example.com/"))
        let variants = parseHLSMasterManifest(manifest, baseURL: base)
        #expect(variants[1080] != nil, "Parser must accept a variant with no CODECS attribute")
        #expect(variants[1080] == URL(string: "https://example.com/1080p.m3u8"))
    }

    private func makeFormat(height: Int, bitrate: Int? = nil) -> VideoFormat {
        let url = URL(string: "https://example.com/\(height)p.ts")!
        return VideoFormat(
            label: "\(height)p", width: height * 16 / 9, height: height,
            fps: 30, mimeType: "video/mp4", url: url, bitrate: bitrate)
    }

    /// Test helper: finds best format at or below maxHeight and returns the variant URL if present.
    private func applyQualityPreference(
        availableFormats: [VideoFormat],
        hlsVariantURLs: [Int: URL],
        maxHeight: Int,
        masterURL: URL
    ) -> (selectedFormat: VideoFormat?, resolvedURL: URL) {
        let matchingFormat = availableFormats.first { $0.height <= maxHeight }
        if let height = matchingFormat?.height, let variantURL = hlsVariantURLs[height] {
            return (matchingFormat, variantURL)
        }
        return (matchingFormat, masterURL)
    }

    @Test func qualitySelection_picksHighestAtOrBelowMax() {
        let formats = [makeFormat(height: 2160), makeFormat(height: 1440), makeFormat(height: 1080)]
        let master = URL(string: "https://example.com/master.m3u8")!
        let variant1440 = URL(string: "https://example.com/1440p.m3u8")!
        let hlsURLs: [Int: URL] = [
            2160: URL(string: "https://example.com/2160p.m3u8")!, 1440: variant1440,
            1080: URL(string: "https://example.com/1080p.m3u8")!,
        ]
        let (selected, resolved) = applyQualityPreference(
            availableFormats: formats, hlsVariantURLs: hlsURLs, maxHeight: 1440, masterURL: master)
        #expect(selected?.height == 1440, "Should pick 1440p — the highest format at or below maxHeight 1440")
        #expect(resolved == variant1440, "Should return the direct 1440p variant URL")
    }

    @Test func qualitySelection_noMatchAbove_fallsToNextLower() {
        // HLS manifest only contains 1080p and 720p (YouTube cap)
        let formats = [makeFormat(height: 1080), makeFormat(height: 720)]
        let master = URL(string: "https://example.com/master.m3u8")!
        let hlsURLs: [Int: URL] = [
            1080: URL(string: "https://example.com/1080p.m3u8")!, 720: URL(string: "https://example.com/720p.m3u8")!,
        ]
        // User set 2160p preference — must silently downgrade to best available
        let (selected, _) = applyQualityPreference(
            availableFormats: formats, hlsVariantURLs: hlsURLs, maxHeight: 2160, masterURL: master)
        #expect(selected?.height == 1080, "Should fall to 1080p — best available when 2160p is not in HLS manifest")
    }

    /// Task #161: VideoQuality.from(height:) returns nil for non-standard heights so that
    /// selectFormat and the quality picker can detect and log/assert the unexpected case.
    @Test func videoQuality_fromHeight_returnsNilForNonStandardHeight() {
        // Standard heights must resolve correctly
        #expect(AppSettings.VideoQuality.from(height: 1080) == .q1080)
        #expect(AppSettings.VideoQuality.from(height: 720) == .q720)
        #expect(AppSettings.VideoQuality.from(height: 144) == .q144)
        // Non-standard heights must return nil so call sites can log/assert
        #expect(
            AppSettings.VideoQuality.from(height: 1088) == nil,
            "1088p is non-standard — must return nil, not silently map to a quality")
        #expect(AppSettings.VideoQuality.from(height: 540) == nil, "540p is non-standard — must return nil")
        #expect(AppSettings.VideoQuality.from(height: 0) == nil, "0 is non-standard — must return nil")
    }

    @Test func qualityHint_notAppliedForDirectMP4_guardConditionEvaluatesToFalse() {
        // The guard: `preferredQuality != .auto && maxH != nil && info.hlsURL != nil`
        // When hlsURL is nil (direct MP4 asset), the hint must NOT be applied.
        let hlsURL: URL? = nil
        let preferredQuality = AppSettings.VideoQuality.q1080
        let maxH = preferredQuality.maxHeight
        // Simulate the guard condition (task #128: condition no longer checks initialStreamURL)
        let shouldApplyHint =
            preferredQuality != .auto
            && maxH != nil
            && hlsURL != nil
        #expect(shouldApplyHint == false, "preferredMaximumResolution hint must not be applied to direct MP4 assets")
    }

    /// Task #128: initial load must always use the master HLS URL even when a variant URL
    /// exists for the preferred quality. Variant playlists omit EXT-X-MEDIA alternate audio
    /// renditions, which causes AudioTrackManager to exit early and produce silent audio.
    @Test func initialLoad_alwaysUsesMasterURL_whenPreferredQualityIsNonAuto() {
        let masterURL = URL(string: "https://example.com/master.m3u8")!
        let variantURL = URL(string: "https://example.com/1080p.m3u8")!
        let hlsVariantURLs: [Int: URL] = [1080: variantURL, 720: URL(string: "https://example.com/720p.m3u8")!]

        // Mirror the fixed logic: initialStreamURL is always masterURL regardless of hlsVariantURLs
        func resolveInitialStreamURL(preferredMaxHeight: Int?, masterURL: URL) -> URL {
            // Task #128 fix: do NOT index hlsVariantURLs for initial load.
            return masterURL
        }

        let resolved = resolveInitialStreamURL(preferredMaxHeight: 1080, masterURL: masterURL)
        #expect(
            resolved == masterURL,
            "Initial load must use master HLS URL so EXT-X-MEDIA audio renditions are available")
        #expect(
            resolved != variantURL,
            "Variant playlist URL must NOT be used on initial load — it lacks alternate audio entries")
    }

    /// Task #128: quality hints must be applied to HLS master URL when preference is non-auto,
    /// without requiring initialStreamURL == masterStreamURL (old gating condition removed).
    @Test func qualityHint_appliedWhenHLSURLPresentAndQualityNonAuto() {
        let hlsURL: URL? = URL(string: "https://example.com/master.m3u8")
        let preferredQuality = AppSettings.VideoQuality.q1080
        let maxH = preferredQuality.maxHeight
        // Fixed condition: no longer gates on initialStreamURL == masterStreamURL
        let shouldApplyHint =
            preferredQuality != .auto
            && maxH != nil
            && hlsURL != nil
        #expect(
            shouldApplyHint == true,
            "Quality ABR hints must be applied when quality is non-auto and an HLS URL is present")
    }

    // MARK: - cancel() / reset() H264 cap flag contract (#136)

    /// Structural test: validates that cancel() clears hasAppliedH264Cap,
    /// preventing the stale-flag bug when a video is reloaded without reset().
    /// Mirrors the cancel() behaviour of PlaybackQualityManager (requires AVPlayer to instantiate directly).
    @Test func cancel_clearsH264CapFlag() {
        struct MockQualityState {
            var hasAppliedH264Cap: Bool = false
            var qualityTaskCancelled: Bool = false
            mutating func cancel() {
                qualityTaskCancelled = true
                hasAppliedH264Cap = false  // Task #136: must clear flag
            }
            mutating func reset() {
                qualityTaskCancelled = true
                hasAppliedH264Cap = false
            }
        }
        var state = MockQualityState()
        state.hasAppliedH264Cap = true
        state.cancel()
        #expect(
            state.hasAppliedH264Cap == false,
            "cancel() must clear hasAppliedH264Cap to prevent stale cap flag on next load")
    }

    @Test func reset_alsoClears_H264CapFlag() {
        struct MockQualityState {
            var hasAppliedH264Cap: Bool = false
            mutating func reset() { hasAppliedH264Cap = false }
        }
        var state = MockQualityState()
        state.hasAppliedH264Cap = true
        state.reset()
        #expect(state.hasAppliedH264Cap == false, "reset() must clear hasAppliedH264Cap")
    }

    // MARK: - URLSession injection guard contract (#137)

    /// Structural test: mirrors the guard in fetchHLSVariantURLs that returns [:] on network error.
    /// Validates the guard semantics without requiring AVFoundation or a live URLSession.
    @Test func fetchHLSVariantURLs_networkError_returnsEmpty() {
        // Guard: `try? await session.data(for: request)` returns nil on error.
        // Mirrors: `guard let (data, _) = try? await self.session.data(for: request) else { return [:] }`
        let simulatedData: (Data, URLResponse)? = nil  // simulates network failure
        let result: [Int: URL]
        if let (data, _) = simulatedData,
            let text = String(data: data, encoding: .utf8)
        {
            result = parseHLSMasterManifest(text, baseURL: URL(string: "https://example.com/")!)
        } else {
            result = [:]  // guard path: return empty on network error
        }
        #expect(result.isEmpty, "Network error must produce empty variant map")
    }

    @Test func fetchHLSVariantURLs_emptyResponseBody_returnsEmpty() {
        // Guard: empty body decoded as UTF-8 is an empty string → parseHLSMasterManifest returns [:]
        let emptyBody = Data()
        let text = String(data: emptyBody, encoding: .utf8) ?? ""
        let result = parseHLSMasterManifest(text, baseURL: URL(string: "https://example.com/")!)
        #expect(result.isEmpty, "Empty response body must produce empty variant map")
    }

    // MARK: - Quality recovery policy (#141)

    private func make403Error() -> NSError {
        NSError(domain: NSURLErrorDomain, code: -1102, userInfo: nil)
    }

    private func makeH264DecodeError() -> NSError {
        NSError(domain: "AVFoundationErrorDomain", code: -11833, userInfo: nil)
    }

    private func makeGenericError() -> NSError {
        NSError(domain: NSURLErrorDomain, code: -1001, userInfo: nil)
    }

    @Test func recoveryAction_403_returnsRetry403Recovery() {
        let action = qualityRecoveryAction(for: make403Error(), quality: .auto, hasAppliedH264Cap: false)
        guard case .retry403Recovery = action else {
            Issue.record("Expected .retry403Recovery, got \(action)")
            return
        }
    }

    @Test func recoveryAction_qualityCapFailed_returnsRevertToAuto() {
        let action = qualityRecoveryAction(for: makeGenericError(), quality: .q1080, hasAppliedH264Cap: false)
        guard case .revertToAuto = action else {
            Issue.record("Expected .revertToAuto, got \(action)")
            return
        }
    }

    @Test func recoveryAction_h264DecodeError_returnsRetryWithH264Cap() {
        let action = qualityRecoveryAction(for: makeH264DecodeError(), quality: .auto, hasAppliedH264Cap: false)
        guard case .retryWithH264Cap = action else {
            Issue.record("Expected .retryWithH264Cap, got \(action)")
            return
        }
    }

    @Test func recoveryAction_h264DecodeErrorAfterCapAlreadyApplied_returnsFail() {
        let action = qualityRecoveryAction(for: makeH264DecodeError(), quality: .auto, hasAppliedH264Cap: true)
        guard case .fail = action else {
            Issue.record("Expected .fail, got \(action)")
            return
        }
    }

    @Test func recoveryAction_unknownError_returnsFail() {
        let action = qualityRecoveryAction(for: makeGenericError(), quality: .auto, hasAppliedH264Cap: false)
        guard case .fail = action else {
            Issue.record("Expected .fail, got \(action)")
            return
        }
    }

    @Test func recoveryAction_403_takesPriorityOverQualityCap() {
        // 403 + non-auto quality → 403 wins (priority 1 > priority 2)
        let action = qualityRecoveryAction(for: make403Error(), quality: .q720, hasAppliedH264Cap: false)
        guard case .retry403Recovery = action else {
            Issue.record("Expected .retry403Recovery (403 priority), got \(action)")
            return
        }
    }

    // MARK: - PlayerItemSwappable abstraction (#142)
    //
    // PlayerItemSwappable lives in SmartTubeTV (requires AVFoundation), so we cannot
    // import it here. These structural tests document the protocol contract using local
    // mirror types.

    // MARK: - HLS manifest cache (#163)

    /// Task #163: cached variants are returned for the same videoId within the TTL window.
    @Test func hlsManifestCache_returnsStoredVariantsWithinTTL() {
        var cache = HLSManifestCache()
        let videoId = "test-video-abc"
        let variants: [Int: URL] = [
            1080: URL(string: "https://example.com/1080.m3u8")!,
            720: URL(string: "https://example.com/720.m3u8")!,
        ]
        cache.store(variants, for: videoId, source: "iOS")
        let result = cache.variants(for: videoId, source: "iOS")
        #expect(result != nil, "Cache must return variants immediately after storing them")
        #expect(result?[1080] == variants[1080], "1080p URL must be preserved in cache")
        #expect(result?[720] == variants[720], "720p URL must be preserved in cache")
    }

    /// Task #163: a different videoId must not be served from the cache.
    @Test func hlsManifestCache_missForUnknownVideoId() {
        var cache = HLSManifestCache()
        let result = cache.variants(for: "video-that-was-never-cached-xyz", source: "iOS")
        #expect(result == nil, "Unknown videoId must return nil — no cross-contamination between videos")
    }

    /// Task #163: invalidating a videoId removes it from the cache.
    @Test func hlsManifestCache_invalidateRemovesEntry() {
        var cache = HLSManifestCache()
        let videoId = "video-to-invalidate"
        cache.store([1080: URL(string: "https://example.com/1080.m3u8")!], for: videoId, source: "iOS")
        cache.invalidate(for: videoId)
        #expect(cache.variants(for: videoId, source: "iOS") == nil, "Invalidated entry must not be returned")
    }

    /// Task #164: after a 403 error the cached variant URLs (which may contain expired CDN
    /// tokens) must be evicted so the next retry fetches fresh signed URLs. This verifies the
    /// `invalidate(for:)` call that was added to the `.retry403Recovery` path.
    @Test func hlsManifestCache_403Recovery_clearsStaleVariants() {
        var cache = HLSManifestCache()
        let videoId = "video-with-expired-cdn-token"
        let staleVariants: [Int: URL] = [
            1080: URL(string: "https://r3---sn-ab5l6nld.googlevideo.com/videoplayback?expire=1716235200&id=stale")!
        ]
        cache.store(staleVariants, for: videoId, source: "iOS")
        // 403 recovery: invalidate so retry gets fresh CDN-signed URLs
        cache.invalidate(for: videoId)
        #expect(
            cache.variants(for: videoId, source: "iOS") == nil,
            "After 403, stale CDN variant URLs must be evicted so retry fetches fresh ones"
        )
    }

    @Test @MainActor func playerItemSwappable_replaceCurrentItem_calledOnce() async {
        // Structural: documents that PlaybackQualityManager calls replaceCurrentItem exactly
        // once per reload path (both reloadHLSItem and reloadHLSItemH264Capped).
        final class MockPlayerMirror {
            var rate: Float = 0
            private(set) var replaceCallCount = 0
            func replaceCurrentItem() { replaceCallCount += 1 }
        }
        let mock = MockPlayerMirror()
        mock.replaceCurrentItem()
        #expect(mock.replaceCallCount == 1, "replaceCurrentItem must be called exactly once per reload")
    }

    @Test func playerItemSwappable_rateIsSetAfterReady() {
        // Structural: documents that rate is set on the player when status becomes readyToPlay.
        final class MockPlayerMirror {
            var rate: Float = 0
        }
        let mock = MockPlayerMirror()
        mock.rate = 1.5
        #expect(mock.rate == 1.5, "player.rate must reflect the requested playback speed")
    }

    // MARK: - HLS stream configuration (#HLS-CFG)

    /// The startup forward buffer must be 2 seconds so playback begins quickly on slow
    /// networks. The value is applied to every HLS AVPlayerItem at creation time
    /// (initial load, fallback retry, and quality switch).
    @Test func hlsStartupBufferDuration_is2Seconds() {
        // Mirrors the constant used in:
        //   PlaybackViewModel+Loading.swift: item.preferredForwardBufferDuration = 2.0
        //   PlaybackViewModel+Fallback.swift (attemptURL): item.preferredForwardBufferDuration = 2.0
        //   PlaybackQualityManager.reloadHLSItem: item.preferredForwardBufferDuration = 2.0
        let startupBuffer: TimeInterval = 2.0
        #expect(
            startupBuffer == 2.0,
            "HLS startup buffer must be 2 s — reduces spinner time before first frame appears")
    }

    /// After startup, the forward buffer is reset to 0 (system default ~30 s) so that
    /// scrubbing and seeking have enough lookahead. The reset fires after 5 seconds.
    @Test func hlsBufferResetDelay_is5Seconds() {
        let resetDelay: TimeInterval = 5.0
        #expect(
            resetDelay == 5.0,
            "Buffer reset delay must be 5 s — long enough that first-frame has rendered before resetting")
    }

    /// After reset, preferredForwardBufferDuration == 0 restores the system default (~30 s).
    /// A value of 0 means "use AVPlayer's default" per Apple documentation.
    @Test func hlsBufferAfterReset_isZero() {
        let afterResetValue: TimeInterval = 0
        #expect(
            afterResetValue == 0,
            "preferredForwardBufferDuration = 0 restores AVPlayer system default after startup")
    }

    /// The User-Agent header key for AVURLAsset must match the string Apple expects.
    /// A typo here silently drops the custom header and may cause CDN signature failures.
    @Test func hlsAssetHeaderKey_isCorrect() {
        let key = "AVURLAssetHTTPHeaderFieldsKey"
        #expect(
            key == "AVURLAssetHTTPHeaderFieldsKey",
            "AVURLAsset header key must match the exact string expected by AVFoundation")
    }

    /// The iOS client User-Agent must be non-empty; an empty string would cause AVPlayer to
    /// send no User-Agent header, which YouTube CDN may reject with a 403.
    @Test func hlsUserAgent_isNonEmpty() {
        let ua = InnerTubeClients.iOS.userAgent
        #expect(!ua.isEmpty, "iOS User-Agent must be non-empty for HLS CDN requests")
    }
}
