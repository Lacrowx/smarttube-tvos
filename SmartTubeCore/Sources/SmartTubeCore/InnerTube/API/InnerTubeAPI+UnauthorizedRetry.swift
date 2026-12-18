import Foundation

extension InnerTubeAPI {

    /// Installs the closure that returns a new access token after a 401 for the token it is
    /// given, or nil when there is none (signed out, refresh failed). The app passes the
    /// sign-in service's refresh.
    public func setTokenRefresher(_ refresher: @escaping @Sendable (String) async -> String?) {
        tokenRefresher = refresher
    }

}
