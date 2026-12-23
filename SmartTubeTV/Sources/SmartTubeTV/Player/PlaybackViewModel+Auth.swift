import Foundation
import SmartTubeCore
import os

// MARK: - Auth Token

extension PlaybackViewModel {

    /// Tracks the signed-in flag for LOGIN_REQUIRED retry logic.
    public func updateAuthToken(_ token: String?) {
        guard token != currentAuthToken else { return }
        let wasAuthenticated = hasAuthToken
        hasAuthToken = token != nil
        currentAuthToken = token
        tvSignIn.isRefused = false
        // Watch-time pings need the token on this API instance (#51).
        Task { await api.setAuthToken(token) }
        if wasAuthenticated, token == nil {
            // Signed out: evict account-bound data
            tracker.setTrackingURLs(nil)
            Task { [preloadCache] in await preloadCache.evictAuthSensitiveData() }
        } else if wasAuthenticated, token != nil {
            // Maybe another account's token: the next videos need tracking URLs of their own. The
            // playing video keeps its own, else the rest of it would never reach the history.
            Task { [preloadCache] in await preloadCache.evictTrackingURLs() }
        }
    }

}
