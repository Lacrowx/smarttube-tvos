import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

// MARK: - Watch-history tracking URLs

extension PlaybackViewModel {
    /// The tracking URLs for this video's watch-history pings: the cached ones, else the
    /// account-bound ones from the signed-in request, else the signed-out player response's.
    /// YouTube drops pings with signed-out values for a signed-in account, so those are not
    /// cached: the next load asks for account-bound ones again.
    func trackingURLs(
        cached: PlaybackTrackingURLs?,
        accountBound: Task<PlaybackTrackingURLs?, Never>?,
        signedOut: PlaybackTrackingURLs?,
        videoId: String
    ) async -> PlaybackTrackingURLs? {
        if let cached {
            playerLog.notice("cache HIT: trackingURLs")
            playerLog.notice("activeTrackingURLs resolved: cached")
            return cached
        }
        if let urls = await accountBound?.value {
            await VideoPreloadCache.shared.store(trackingURLs: urls, for: videoId)
            playerLog.notice("activeTrackingURLs resolved: account-bound")
            return urls
        }
        playerLog.notice("activeTrackingURLs resolved: \(signedOut == nil ? "none" : "signed-out response")")
        return signedOut
    }
}
