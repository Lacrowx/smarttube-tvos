import Foundation
import SmartTubeCore
import os

// MARK: - Auth Token

extension PlaybackViewModel {

    /// Tracks the signed-in flag for LOGIN_REQUIRED retry logic.
    public func updateAuthToken(_ token: String?) {
        let wasAuthenticated = hasAuthToken
        hasAuthToken = token != nil
        currentAuthToken = token
        // Watch-time pings need the token on this API instance (#51).
        Task { await api.setAuthToken(token) }
        if wasAuthenticated, token == nil {
            // Signed out: evict account-bound cache data
            Task { [preloadCache] in await preloadCache.evictAuthSensitiveData() }
        } else if wasAuthenticated, token != nil {
            // Token refreshed: tracking URLs bound to the old token are stale.
            // Also clear the tracker so in-flight checkpoints don't use stale URLs.
            tracker.setTrackingURLs(nil)
            Task { [preloadCache] in await preloadCache.evictTrackingURLs() }
        }
    }

}
