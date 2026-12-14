import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

// MARK: - Watch-history tracking URLs

/// One video's tracking-URL sources: cached URLs, or the account-bound request in flight.
struct TrackingInputs {
    let videoId: String
    let cached: PlaybackTrackingURLs?
    let accountBound: Task<PlaybackTrackingURLs?, Never>?
}

extension PlaybackViewModel {
    /// Starts the account-bound tracking-URL request for `videoId` unless `cached` URLs are
    /// there or YouTube is blocking this network (every extra request from a blocked IP can
    /// extend the block), and keeps both in `trackingInputs`. Returns the request.
    func startTrackingURLs(videoId: String, cached: PlaybackTrackingURLs?) async -> Task<PlaybackTrackingURLs?, Never>?
    {
        var task: Task<PlaybackTrackingURLs?, Never>?
        if cached == nil, await !preloadCache.isPausedForNetworkBlock {
            task = Task { [api] in await api.fetchAuthenticatedTrackingURLs(videoId: videoId) }
        }
        session.trackingInputs = TrackingInputs(videoId: videoId, cached: cached, accountBound: task)
        return task
    }

    /// The tracking-URL sources the load kept for `videoId`; none for another video.
    func trackingInputs(for videoId: String) -> TrackingInputs? {
        session.trackingInputs?.videoId == videoId ? session.trackingInputs : nil
    }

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
            await preloadCache.store(trackingURLs: urls, for: videoId)
            playerLog.notice("activeTrackingURLs resolved: account-bound")
            return urls
        }
        playerLog.notice("activeTrackingURLs resolved: \(signedOut == nil ? "none" : "signed-out response")")
        return signedOut
    }
}
