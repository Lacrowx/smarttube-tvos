import Foundation
import Observation
import SmartTubeCore
import os

let authLog = AppLogger(category: "Auth")

// MARK: - AuthService
//
// Google OAuth 2.0 **Device Authorization Grant** flow (RFC 8628).
//
// Same client credentials as Android SmartTube, scraped from YouTube's base.js
// (see YouTubeClientCredentialsFetcher in SmartTubeCore). No redirect URI.

@MainActor
@Observable
public final class AuthService {

    // MARK: - Observable state

    public internal(set) var isSignedIn: Bool = false
    public internal(set) var accountName: String?
    public internal(set) var accountAvatarURL: URL?
    /// Every channel of the signed-in account (primary + Brand Accounts), from accounts_list.
    public internal(set) var channels: [YouTubeChannel] = []
    /// Selected Brand Account; nil = primary account. Mirrored into ActiveChannel.shared.
    public internal(set) var activePageId: String?
    /// Bumped when whose data the app shows changes: sign-in, sign-out, another channel.
    /// A refreshed token for the same account leaves it alone.
    public internal(set) var accountGeneration = 0
    public var error: Error?

    /// Non-nil while waiting for the user to enter the code at youtube.com/activate.
    /// `internal(set)` so extension files (e.g. AuthService+DeviceFlow) can clear it.
    public internal(set) var pendingActivation: ActivationInfo?

    // MARK: - ActivationInfo

    public struct ActivationInfo: Sendable {
        /// The short code the user types at youtube.com/activate (e.g. "ABCD-1234").
        public let userCode: String
        /// Typically https://yt.be/activate (as used by the Android SmartTube client).
        public let verificationURL: URL
        /// When this activation attempt expires.
        public let expiresAt: Date

        /// Google's page with the code filled in: https://www.google.com/device?user_code=XXXX-XXXX
        var approvalURL: URL {
            verificationURL.appending(queryItems: [URLQueryItem(name: "user_code", value: userCode)])
        }
    }

    // MARK: - Internal state
    // Properties below are `internal` (no keyword) so extension files in this
    // module can read and write them without going through private accessors.

    public internal(set) var accessToken: String?
    var refreshToken: String?
    var tokenExpiry: Date?
    var pollTask: Task<Void, Never>?

    var credentialsFetcher = YouTubeClientCredentialsFetcher()
    // `gdata` + `youtube-paid-content`: the TV API calls. `openid` and `youtube` were added for a
    // website-cookie exchange that Google never allowed; kept so sign-ins stay as they are.
    // `accounts.reauth` is NOT grantable by the YouTube TV device-code client: the /device/code
    // request fails and so does sign-in.
    var scope =
        "openid http://gdata.youtube.com https://www.googleapis.com/auth/youtube-paid-content https://www.googleapis.com/auth/youtube"
    /// The proactive refresh; internal so tests can await it.
    var tokenRefreshTask: Task<Void, Never>?
    /// True while the proactive task refreshes: a reschedule then must not cancel it.
    var proactiveRefreshRunning = false
    /// Bumped by every schedule: a proactive task that failed after another took over (a
    /// failed `refreshIfNeeded()` reschedules too) leaves the retries to that one.
    var proactiveRefreshGeneration = 0
    /// The OAuth client that issued the refresh token. Nil for sign-ins stored before it was
    /// kept; those refresh with whatever `credentialsFetcher` returns.
    var tokenCredentials: YouTubeClientCredentials?
    /// Bumped by sign-out, so a refresh that finishes afterwards does not sign back in.
    var sessionGeneration = 0
    /// The refresh in flight, shared by every path that refreshes (`sharedRefresh`).
    var refreshInFlight: Task<String, any Error>?
    /// Session for the OAuth endpoints and the account list; tests pass a stubbed one.
    var tokenSession = URLSession.shared
    /// First wait before a failed refresh is tried again; doubles per failure.
    var refreshRetryDelay: TimeInterval = 1

    // State persisted across foreground/background transitions so that the
    // poll loop can be restarted without re-requesting a device code.
    private var currentDeviceCode: String?
    var currentInterval: TimeInterval = 5
    private var currentCreds: YouTubeClientCredentials?
    /// The sign-in whose code is still on its way. nil once it came, failed or was cancelled.
    private var signInAttempt: UUID?

    public let tokenManager: TokenManager
    /// Where `.activeChannelDidChange` is posted. RootView observes `.default`.
    let notificationCenter: NotificationCenter

    // MARK: - Static endpoint URLs (known-valid literals)

    static let deviceCodeURL = URL(string: "https://oauth2.googleapis.com/device/code")!
    static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    static let accountsListURL = URL(string: "https://www.youtube.com/youtubei/v1/account/accounts_list")!

    /// Defaults are the app's Keychain service and `NotificationCenter.default`.
    /// Tests pass a unique `keychainService` and a private center so they never
    /// share stored auth state or reload other tests' feed view models.
    public init(tokenManager: TokenManager = TokenManager(), notificationCenter: NotificationCenter = .default) {
        self.tokenManager = tokenManager
        self.notificationCenter = notificationCenter
        loadFromKeychain()
        // Signed in without account info (stored by an older version): refresh it silently.
        if isSignedIn && accountName == nil {
            Task {
                do { try await fetchUserInfo() } catch {
                    authLog.error("fetchUserInfo on init failed: \(String(describing: error))")
                }
            }
        }
    }

    // MARK: - Public API

    /// Requests a device code and exposes the user_code.
    public func beginSignIn() async {
        guard signInAttempt == nil else {
            authLog.notice("beginSignIn() — already in progress, ignoring duplicate call")
            return
        }
        let attempt = UUID()
        signInAttempt = attempt
        defer { if signInAttempt == attempt { signInAttempt = nil } }
        pollTask?.cancel()
        error = nil
        pendingActivation = nil
        authLog.notice("beginSignIn() — fetching credentials…")

        let creds = await credentialsFetcher.credentials()
        guard signInAttempt == attempt else { return }
        authLog.notice("Using clientId: \(creds.clientId)")

        do {
            let deviceResponse = try await retryWithBackoff { [self] in
                try await requestDeviceCode(creds: creds)
            }
            guard signInAttempt == attempt else { return }
            authLog.notice(
                "✅ Got device code. userCode=\(deviceResponse.userCode) expiresIn=\(deviceResponse.expiresIn)s interval=\(deviceResponse.interval)s"
            )
            let expiresAt = Date().addingTimeInterval(TimeInterval(deviceResponse.expiresIn))
            let fallbackURL = URL(string: "https://yt.be/activate") ?? URL(string: "https://youtube.com/activate")!
            let verURL = URL(string: deviceResponse.verificationURL) ?? fallbackURL

            pendingActivation = ActivationInfo(
                userCode: deviceResponse.userCode,
                verificationURL: verURL,
                expiresAt: expiresAt
            )

            let interval = max(TimeInterval(deviceResponse.interval), 5)
            currentDeviceCode = deviceResponse.deviceCode
            currentInterval = interval
            currentCreds = creds
            pollTask = Task { [weak self] in
                await self?.pollForToken(
                    deviceCode: deviceResponse.deviceCode,
                    interval: interval,
                    creds: creds)
            }
        } catch {
            guard signInAttempt == attempt else { return }
            authLog.error("❌ beginSignIn error: \(String(describing: error))")
            self.error = error
        }
    }

    public func cancelSignIn() {
        signInAttempt = nil
        pollTask?.cancel()
        pollTask = nil
        pendingActivation = nil
        currentDeviceCode = nil
        currentCreds = nil
    }

    /// Call when the app returns to the foreground while a sign-in is in progress.
    public func handleForeground() {
        guard !isSignedIn, accessToken == nil else { return }
        guard let pending = pendingActivation, pending.expiresAt > Date() else { return }
        guard let deviceCode = currentDeviceCode, let creds = currentCreds else { return }
        authLog.notice("handleForeground() — restarting poll immediately")
        pollTask?.cancel()
        let interval = currentInterval
        pollTask = Task { [weak self] in
            await self?.pollForToken(
                deviceCode: deviceCode,
                interval: interval,
                creds: creds,
                pollImmediately: true)
        }
    }

    /// Refreshes the access token now if it has expired or will expire within the next 5 minutes.
    /// Safe to call on every app-active transition. No-op when not signed in.
    public func refreshIfNeeded() async {
        guard isSignedIn, let expiry = tokenExpiry else { return }
        guard expiry.timeIntervalSinceNow < 5 * 60 else { return }
        guard refreshToken != nil else { return }
        authLog.notice("refreshIfNeeded() — token expires soon, refreshing")
        do {
            _ = try await sharedRefresh(maxAttempts: 3)
        } catch {
            authLog.error("refreshIfNeeded() failed: \(String(describing: error))")
            if isSignedIn { scheduleProactiveRefresh(failures: 1) }
        }
    }

    public func signOut() {
        endSession()
        pollTask?.cancel()
        pollTask = nil
        tokenRefreshTask?.cancel()
        tokenRefreshTask = nil
        accessToken = nil
        refreshToken = nil
        tokenExpiry = nil
        accountName = nil
        accountAvatarURL = nil
        resetChannels()
        isSignedIn = false
        pendingActivation = nil
        clearKeychain()
        accountGeneration += 1
    }

    public func validAccessToken() async throws -> String {
        if let t = accessToken, let exp = tokenExpiry, exp > Date() { return t }
        return try await sharedRefresh(maxAttempts: 2)
    }

    /// The access token a feed loads with. At the app's start the stored one has often expired: this
    /// waits for the next one, or the feed would first load signed out. Nil when there is none to get.
    public func tokenForFeeds() async -> String? {
        guard isSignedIn, accessToken == nil else { return accessToken }
        return try? await sharedRefresh(maxAttempts: 1)
    }

    // MARK: - Proactive token refresh

    /// Schedules a background Task that sleeps until 5 minutes before expiry, then refreshes.
    /// After `failures` failed attempts it waits `refreshRetryDelay` doubled per failure instead.
    func scheduleProactiveRefresh(failures: Int = 0) {
        if !proactiveRefreshRunning { tokenRefreshTask?.cancel() }
        guard let expiry = tokenExpiry, refreshToken != nil else { return }
        let delay =
            failures > 0
            ? Self.retryDelay(base: refreshRetryDelay, failures: failures)
            : max(expiry.timeIntervalSinceNow - 5 * 60, 0)
        authLog.notice("scheduleProactiveRefresh() — refreshing in \(Int(delay))s")
        proactiveRefreshGeneration += 1
        let generation = proactiveRefreshGeneration
        tokenRefreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            guard self.isSignedIn, self.refreshToken != nil else { return }
            self.proactiveRefreshRunning = true
            defer { self.proactiveRefreshRunning = false }
            do {
                // A successful refresh schedules the next one (`refreshAccessToken`).
                _ = try await self.sharedRefresh(maxAttempts: 1)
                authLog.notice("scheduleProactiveRefresh() — token refreshed ✅")
            } catch {
                authLog.error("scheduleProactiveRefresh() failed: \(String(describing: error))")
                guard !Task.isCancelled, self.isSignedIn, generation == self.proactiveRefreshGeneration else { return }
                self.scheduleProactiveRefresh(failures: failures + 1)
            }
        }
    }
}
