import Foundation
import os

private let retryLog = Logger(subsystem: appSubsystem, category: "InnerTube")

extension InnerTubeAPI {

    /// Installs the closure that returns a new access token after a 401, or nil when there
    /// is none (signed out, refresh failed). The app passes the sign-in service's refresh.
    public func setTokenRefresher(_ refresher: @escaping @Sendable () async -> String?) {
        tokenRefresher = refresher
    }

    /// Authenticated TVHTML5 request (see `sendTV`). A 401 on a request that carried the
    /// stored token asks `tokenRefresher` for a new one and retries once with it.
    /// Requests without a token, or with an explicit one, are sent once.
    func postTV(
        endpoint: String,
        body: [String: Any],
        useAuth: Bool = true,
        explicitBearerToken: String? = nil
    ) async throws -> [String: Any] {
        do {
            return try await sendTV(
                endpoint: endpoint, body: body, useAuth: useAuth, explicitBearerToken: explicitBearerToken)
        } catch APIError.httpError(401) where explicitBearerToken == nil && useAuth && authToken != nil {
            guard let refresher = tokenRefresher, let token = await refresher() else {
                throw APIError.httpError(401)
            }
            retryLog.notice("/\(endpoint, privacy: .public) [TV] 401 — retrying once with a refreshed token")
            authToken = token
            return try await sendTV(endpoint: endpoint, body: body, useAuth: true)
        }
    }
}
