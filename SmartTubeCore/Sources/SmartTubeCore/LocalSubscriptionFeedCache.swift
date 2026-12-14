import Foundation

// MARK: - LocalSubscriptionFeedCache
//
// Per-channel TTL cache; avoids refetching RSS when the user navigates away and back.

public actor LocalSubscriptionFeedCache {

    // MARK: - Singleton

    public static let shared = LocalSubscriptionFeedCache()

    // MARK: - TTL

    /// Cache lifetime — matches FreeTube's implicit refresh behaviour.
    static let ttl: TimeInterval = 15 * 60

    // MARK: - State

    private var cache = TTLCache<String, [Video]>(ttl: LocalSubscriptionFeedCache.ttl)

    public init() {}

    // MARK: - Public API

    /// Returns cached videos for `channelId` if still within TTL; nil if stale or missing.
    public func videos(for channelId: String) -> [Video]? {
        cache.get(channelId)
    }

    public func store(videos: [Video], for channelId: String) {
        cache.set(videos, for: channelId)
    }

}
