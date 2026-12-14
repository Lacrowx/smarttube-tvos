import Foundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

extension PlaybackViewModel {
    /// The variant playlists of `hlsURL` for a playback attempt, fetched fresh. When the fetch
    /// returns nothing, the variants cached for the same video and stream source fill in, but
    /// only for the quality menu: `fromCache` tells the caller to play the master URL instead
    /// of a cached (possibly expired) variant.
    func hlsVariantURLs(
        for hlsURL: URL, videoId: String, label: String, policy: HLSPlaybackPolicy
    ) async -> (variants: [Int: URL], fromCache: Bool) {
        let source = HLSManifestCache.source(forAttemptLabel: label)
        let fetched =
            policy.filtersMasterManifest
            ? await qualityManager.fetchHLSVariantURLs(url: hlsURL, userAgent: policy.userAgent)
            : await fetchHLSVariantURLs(url: hlsURL)
        // A cancelled fetch's answer (or its empty one) says nothing about the stream.
        guard !Task.isCancelled else { return ([:], false) }
        if !fetched.isEmpty {
            PlaybackQualityManager.cacheHLSVariants(fetched, for: videoId, source: source)
            return (fetched, false)
        }
        guard let cached = PlaybackQualityManager.cachedHLSVariants(for: videoId, source: source) else {
            return ([:], false)
        }
        playerLog.notice("[\(label)] HLS: fetch empty, cached variants for the menu only (\(cached.count))")
        return (cached, true)
    }
}
