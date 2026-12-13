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
        if (statusCode == 400 || statusCode == 401),
            let errJson = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let oauthError = errJson["error"] as? String,
            oauthError == "invalid_grant"
        {
            authLog.error("refreshAccessToken: permanent failure (\(oauthError)) — signing out")
            signOut()
            throw AuthError.tokenExchangeFailed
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

    /// Remembers the OAuth client that issued or refreshed the token, in memory and keychain.
    func keepClientCredentials(_ creds: YouTubeClientCredentials) {
        guard tokenCredentials?.clientId != creds.clientId || tokenCredentials?.clientSecret != creds.clientSecret
        else { return }
        tokenCredentials = creds
        Task { await tokenManager.setClientCredentials(creds) }
    }

    /// Called when a signed-in request came back 401: refreshes now, whatever the stored
    /// expiry says, and returns the new token (nil when signed out or the refresh failed).
    /// Requests that hit a 401 while a refresh runs share it.
    public func refreshAfterUnauthorized() async -> String? {
        if let unauthorizedRefresh { return await unauthorizedRefresh.value }
        guard isSignedIn, let refresh = refreshToken else { return nil }
        let task = Task<String?, Never> { [self] in
            let creds = await refreshCredentials()
            do {
                try await refreshAccessToken(refreshToken: refresh, creds: creds)
                return accessToken
            } catch {
                authLog.error("refreshAfterUnauthorized() failed: \(String(describing: error))")
                return nil
            }
        }
        unauthorizedRefresh = task
        let token = await task.value
        unauthorizedRefresh = nil
        return token
    }

    /// Ends the current session for any refresh still in flight.
    func endSession() {
        sessionGeneration += 1
        unauthorizedRefresh?.cancel()
        unauthorizedRefresh = nil
        tokenCredentials = nil
    }

    /// Wait before retry number `failures` (1-based): `base` doubled per failure, at most 15 minutes.
    static func retryDelay(base: TimeInterval, failures: Int) -> TimeInterval {
        min(base * pow(2, Double(max(failures - 1, 0))), 15 * 60)
    }
}
