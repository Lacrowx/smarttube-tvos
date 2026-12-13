import Foundation

// MARK: - HLS Manifest Cache

/// In-memory cache for HLS variant URL maps, per video and stream source.
///
/// Populated after each successful variant fetch. Consulted only when a later fetch for the
/// same video and source returns nothing, and then only for the quality menu: a cached
/// variant URL is never played directly, since it may have expired. Survives video-to-video
/// navigation (unlike `hlsVariantURLs` on the manager, which is cleared on `reset()`).
///
/// - TTL: 30 minutes — YouTube CDN tokens typically live hours; `invalidate(for:)` handles 403s on retry.
/// - Capacity: 30 entries — matches `VideoPreloadCache` LRU limit; eviction is
///   oldest-first by `fetchedAt` date.
public struct HLSManifestCache {

    // MARK: - Shared instance

    /// The shared singleton. Access is compiler-enforced to `@MainActor` at every call site.
    /// All callers (`PlaybackQualityManager`, `PlaybackViewModel`) are already `@MainActor`.
    @MainActor public static var shared = HLSManifestCache()

    // MARK: - Configuration

    public static let ttl: TimeInterval = 30 * 60
    public static let maxEntries = 30

    // MARK: - Storage

    /// Variant playlists are signed for the client that fetched them, so entries are keyed by
    /// video and stream source: one client's variants are never offered to another client.
    private struct Key: Hashable {
        let videoId: String
        let source: String
    }

    private var cache = TTLCache<Key, [Int: URL]>(ttl: HLSManifestCache.ttl, maxEntries: HLSManifestCache.maxEntries)

    // MARK: - Interface

    /// Returns cached variant URLs for `videoId` from `source` if the entry is within the TTL.
    public mutating func variants(for videoId: String, source: String) -> [Int: URL]? {
        cache.get(Key(videoId: videoId, source: source))
    }

    /// Stores variant URLs for `videoId` from `source`. Evicts the oldest entry when at capacity.
    public mutating func store(_ variants: [Int: URL], for videoId: String, source: String) {
        cache.set(variants, for: Key(videoId: videoId, source: source))
    }

    /// Removes the entry of one stream source (e.g. after its attempt failed).
    public mutating func invalidate(for videoId: String, source: String) {
        cache.invalidate(Key(videoId: videoId, source: source))
    }

    /// Removes every stream source's entry for a video (e.g. after a 403 to force a fresh fetch).
    public mutating func invalidate(for videoId: String) {
        cache.invalidate { $0.videoId == videoId }
    }

    /// The stream source of a playback attempt label: the client part without the attempt
    /// number or the HLS suffix, so `iOS[2]/HLS` and `iOS[1]/HLS-late` share `iOS`.
    public static func source(forAttemptLabel label: String) -> String {
        var source = label.replacingOccurrences(of: #"\[\d+\]"#, with: "", options: .regularExpression)
        for suffix in ["/HLS-late", "/HLS"] where source.hasSuffix(suffix) {
            source.removeLast(suffix.count)
            break
        }
        return source
    }
}
