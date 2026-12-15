import Foundation
import SmartTubeCore

extension AuthService {

    // MARK: - Token refresh

    func refreshAccessToken(refreshToken: String, creds: YouTubeClientCredentials) async throws {
        var req = URLRequest(url: Self.tokenURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = formEncode([
            "refresh_token": refreshToken,
            "client_id": creds.clientId,
            "client_secret": creds.clientSecret,
            "grant_type": "refresh_token",
        ])

        let generation = sessionGeneration
        let (data, response) = try await tokenSession.data(for: req)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

        // Signed out while the request ran: drop the answer, or it would sign back in.
        guard generation == sessionGeneration else {
            authLog.notice("refreshAccessToken: signed out meanwhile — ignoring the response")
            throw AuthError.notSignedIn
        }

        // Only `invalid_grant` means the refresh token itself is revoked or expired. A client
        // error (`invalid_client`, `unauthorized_client`) says nothing about the sign-in, so
        // it is thrown like any other failure and the user stays signed in.
        if statusCode == 400 || statusCode == 401,
            let errJson = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let oauthError = errJson["error"] as? String,
            oauthError == "invalid_grant"
        {
            authLog.error("refreshAccessToken: permanent failure (\(oauthError)) — signing out")
            signOut()
            throw AuthError.tokenExchangeFailed
        }

        // The kept OAuth client was rejected: forget it and try the current one once.
        if Self.isClientRejection(statusCode: statusCode, body: data), let kept = tokenCredentials, kept == creds {
            try await refreshWithCurrentClient(refreshToken: refreshToken, rejected: kept)
            return
        }

        guard (200..<300).contains(statusCode),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw AuthError.tokenExchangeFailed }

        accessToken = json["access_token"] as? String
        if let exp = json["expires_in"] as? TimeInterval {
            tokenExpiry = Date().addingTimeInterval(exp - 60)
        }
        isSignedIn = accessToken != nil
        saveToKeychain()
        keepClientCredentials(creds)
        scheduleProactiveRefresh()
    }

    /// The OAuth client to refresh with: the one that issued the token when it is known,
    /// otherwise (sign-ins stored before it was kept) the current one.
    func refreshCredentials() async -> YouTubeClientCredentials {
        if let tokenCredentials { return tokenCredentials }
        return await credentialsFetcher.credentials()
    }

    /// Whether the token endpoint rejected the OAuth client (`invalid_client`,
    /// `unauthorized_client`) rather than the sign-in.
    static func isClientRejection(statusCode: Int, body: Data) -> Bool {
        guard statusCode == 400 || statusCode == 401,
            let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
            let error = json["error"] as? String
        else { return false }
        return error == "invalid_client" || error == "unauthorized_client"
    }

    /// The kept OAuth client was rejected, so every later refresh with it would fail while the
    /// user stays signed in: forgets it (memory and keychain) and refreshes once with the
    /// current client. Throws, without signing out, when that is the same client or fails too.
    private func refreshWithCurrentClient(refreshToken: String, rejected: YouTubeClientCredentials) async throws {
        authLog.error("refreshAccessToken: the kept OAuth client was rejected — trying the current one")
        tokenCredentials = nil
        await tokenManager.clearClientCredentials()
        let current = await credentialsFetcher.credentials()
        guard current != rejected else { throw AuthError.tokenExchangeFailed }
        try await refreshAccessToken(refreshToken: refreshToken, creds: current)
    }

    /// Remembers the OAuth client that issued or refreshed the token, in memory and keychain.
    func keepClientCredentials(_ creds: YouTubeClientCredentials) {
        guard tokenCredentials?.clientId != creds.clientId || tokenCredentials?.clientSecret != creds.clientSecret
        else { return }
        tokenCredentials = creds
        Task { await tokenManager.setClientCredentials(creds) }
    }

    /// Called when a signed-in request came back 401 for `rejected`: refreshes now, whatever the
    /// stored expiry says, and returns the new token (nil when signed out or the refresh failed).
    /// Requests that hit a 401 while a refresh runs share it.
    public func refreshAfterUnauthorized(rejecting rejected: String) async -> String? {
        // Sent before the last refresh finished: its token is already replaced.
        if let current = accessToken, current != rejected, let expiry = tokenExpiry, expiry > Date() {
            return current
        }
        guard refreshInFlight != nil || isSignedIn else { return nil }
        do {
            return try await sharedRefresh(maxAttempts: 1)
        } catch {
            authLog.error("refreshAfterUnauthorized() failed: \(String(describing: error))")
            return nil
        }
    }

    /// Refreshes the access token and returns it, or joins the refresh already running: every
    /// refresh path goes through here, so only one token request is in flight at a time.
    /// `maxAttempts` (network errors retried with backoff) applies when this call starts it.
    func sharedRefresh(maxAttempts: Int) async throws -> String {
        if let refreshInFlight { return try await refreshInFlight.value }
        guard let refresh = refreshToken else { throw AuthError.notSignedIn }
        let task = Task<String, any Error> { [self] in
            let creds = await refreshCredentials()
            try await retryWithBackoff(maxAttempts: maxAttempts, initialDelay: refreshRetryDelay) { [self] in
                try await refreshAccessToken(refreshToken: refresh, creds: creds)
            }
            guard let token = accessToken else { throw AuthError.notSignedIn }
            return token
        }
        refreshInFlight = task
        defer { if refreshInFlight == task { refreshInFlight = nil } }
        return try await task.value
    }

    /// Ends the current session for any refresh still in flight.
    func endSession() {
        sessionGeneration += 1
        refreshInFlight?.cancel()
        refreshInFlight = nil
        tokenCredentials = nil
    }

    /// Wait before retry number `failures` (1-based): `base` doubled per failure, at most 15 minutes.
    static func retryDelay(base: TimeInterval, failures: Int) -> TimeInterval {
        min(base * pow(2, Double(max(failures - 1, 0))), 15 * 60)
    }
}
