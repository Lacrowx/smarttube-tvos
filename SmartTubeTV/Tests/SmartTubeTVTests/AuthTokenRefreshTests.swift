import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - Token refresh
//
// The OAuth token endpoint is stubbed with a protocol that holds each request until the
// test answers it, so a test can act (sign out, fail, succeed) at a known point.

private final class GatedTokenURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var pending = AsyncStream<GatedTokenURLProtocol>.makeStream()
    /// Requests started since `reset()`.
    nonisolated(unsafe) static var requestCount = 0
    private static let testHeader = "X-Test"
    nonisolated(unsafe) private static var test = ""

    /// Starts a test. Requests of the tests before, which can still arrive, are left without an answer.
    /// - Returns: the header that marks the test's own requests.
    static func reset() -> [String: String] {
        test = UUID().uuidString
        pending = AsyncStream<GatedTokenURLProtocol>.makeStream()
        requestCount = 0
        return [testHeader: test]
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /// The form body of the held request (URLSession moves it into a stream).
    var formBody: String {
        guard let stream = request.httpBodyStream else {
            return request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    override func startLoading() {
        guard request.value(forHTTPHeaderField: Self.testHeader) == Self.test else { return }
        Self.requestCount += 1
        nonisolated(unsafe) let held = self
        Self.pending.continuation.yield(held)
    }

    func respond(status: Int, json: String) {
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    func fail() { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) }

    override func stopLoading() {}
}

private let freshToken = #"{"access_token":"fresh-token","expires_in":3600}"#
private let accountsList = """
    {"contents":[{"accountSectionListRenderer":{"contents":[{"accountItemSectionRenderer":{"contents":[\
    {"accountItem":{"accountName":{"simpleText":"Account A"},"isSelected":true}}]}}]}}]}
    """

@MainActor
private func signedInAuth(
    expiresIn: TimeInterval = 60,
    tokenManager: TokenManager = TokenManager(keychainService: "test-auth-refresh-\(UUID().uuidString)")
) -> AuthService {
    let testHeader = GatedTokenURLProtocol.reset()
    let auth = AuthService(tokenManager: tokenManager, notificationCenter: NotificationCenter())
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [GatedTokenURLProtocol.self]
    config.httpAdditionalHeaders = testHeader
    auth.tokenSession = URLSession(configuration: config)
    // The current OAuth client's page fetch goes to the stub too: no live network.
    auth.credentialsFetcher = YouTubeClientCredentialsFetcher(session: auth.tokenSession)
    auth.refreshRetryDelay = 0
    auth.tokenCredentials = YouTubeClientCredentials(clientId: "issuing-client", clientSecret: "issuing-secret")
    auth.accessToken = "old-token"
    auth.refreshToken = "refresh-token"
    auth.tokenExpiry = Date().addingTimeInterval(expiresIn)
    auth.isSignedIn = true
    return auth
}

@MainActor
private func nextRequest() async throws -> GatedTokenURLProtocol {
    var iterator = GatedTokenURLProtocol.pending.stream.makeAsyncIterator()
    return try #require(await iterator.next())
}

@MainActor
@Suite("AuthService token refresh", .serialized)
struct AuthTokenRefreshTests {

    @Test("a refresh that fails on the network is tried again")
    func refreshIfNeededRetries() async throws {
        let auth = signedInAuth()
        let refresh = Task { await auth.refreshIfNeeded() }
        try await nextRequest().fail()
        try await nextRequest().respond(status: 200, json: freshToken)
        await refresh.value
        #expect(auth.accessToken == "fresh-token")
    }

    @Test("a sign-in cancelled while its code is on the way doesn't wait for the code to be entered")
    func cancelledSignIn() async throws {
        let auth = signedInAuth()
        auth.signOut()
        let signIn = Task { await auth.beginSignIn() }
        try await nextRequest().fail()  // the page with the OAuth client
        let code = try await nextRequest()
        auth.cancelSignIn()
        code.respond(
            status: 200,
            json:
                #"{"device_code":"d","user_code":"ABCD","verification_url":"https://yt.be/activate","expires_in":1800}"#
        )
        await signIn.value
        #expect(auth.pendingActivation == nil)
        #expect(auth.pollTask == nil)
        #expect(auth.error == nil)
    }

    @Test("the proactive refresh schedules itself again after a failure")
    func proactiveRefreshReschedules() async throws {
        let auth = signedInAuth(expiresIn: 0)
        auth.scheduleProactiveRefresh()
        try await nextRequest().fail()
        let second = try await nextRequest()
        let retryTask = auth.tokenRefreshTask
        second.respond(status: 200, json: freshToken)
        await retryTask?.value
        #expect(auth.accessToken == "fresh-token")
    }

    @Test("every refresh path shares the one refresh in flight")
    func refreshesAreCoalesced() async throws {
        let auth = signedInAuth(expiresIn: 0)
        let unauthorized = Task { await auth.refreshAfterUnauthorized(rejecting: "old-token") }
        let request = try await nextRequest()
        // Queued on the main actor ahead of the response, so they join the running refresh.
        let valid = Task { try await auth.validAccessToken() }
        let ifNeeded = Task { await auth.refreshIfNeeded() }
        request.respond(status: 200, json: freshToken)

        #expect(await unauthorized.value == "fresh-token")
        #expect(try await valid.value == "fresh-token")
        await ifNeeded.value
        #expect(GatedTokenURLProtocol.requestCount == 1)
        auth.signOut()
    }

    @Test("the proactive refresh does not cancel itself when it reschedules")
    func proactiveRefreshDoesNotCancelItself() async throws {
        let auth = signedInAuth(expiresIn: 0)
        auth.scheduleProactiveRefresh()
        let proactive = auth.tokenRefreshTask
        try await nextRequest().respond(status: 200, json: freshToken)
        await proactive?.value

        #expect(auth.accessToken == "fresh-token")
        #expect(proactive?.isCancelled == false)
        #expect(auth.tokenRefreshTask != nil && auth.tokenRefreshTask != proactive)
        auth.signOut()
    }

    @Test("a refresh that completes after sign-out does not sign back in")
    func refreshAfterSignOutIsDropped() async throws {
        let auth = signedInAuth()
        let refresh = Task { await auth.refreshAfterUnauthorized(rejecting: "old-token") }
        let request = try await nextRequest()
        auth.signOut()
        request.respond(status: 200, json: freshToken)
        #expect(await refresh.value == nil)
        #expect(!auth.isSignedIn)
        #expect(auth.accessToken == nil)
    }

    @Test("a 401 refresh returns the new token")
    func refreshAfterUnauthorizedReturnsToken() async throws {
        let auth = signedInAuth(expiresIn: 3000)
        let refresh = Task { await auth.refreshAfterUnauthorized(rejecting: "old-token") }
        try await nextRequest().respond(status: 200, json: freshToken)
        #expect(await refresh.value == "fresh-token")
    }

    @Test("a 401 for a token that was already replaced returns the new one without refreshing")
    func unauthorizedWithReplacedToken() async {
        let auth = signedInAuth(expiresIn: 3000)
        #expect(await auth.refreshAfterUnauthorized(rejecting: "older-token") == "old-token")
        #expect(GatedTokenURLProtocol.requestCount == 0)
    }

    @Test("a feed waits for the token of a sign-in that expired while the app was closed")
    func feedWaitsForTheToken() async throws {
        let auth = signedInAuth(expiresIn: 0)
        auth.accessToken = nil
        let feed = Task { await auth.tokenForFeeds() }
        try await nextRequest().respond(status: 200, json: freshToken)
        #expect(await feed.value == "fresh-token")
        auth.signOut()
    }

    @Test("without a connection a feed goes on signed out, and the sign-in stays")
    func feedWithoutAConnection() async throws {
        let auth = signedInAuth(expiresIn: 0)
        auth.accessToken = nil
        let feed = Task { await auth.tokenForFeeds() }
        try await nextRequest().fail()
        #expect(await feed.value == nil)
        #expect(auth.isSignedIn)
        auth.signOut()
    }

    @Test("refreshes use the OAuth client that issued the token")
    func refreshUsesIssuingClient() async throws {
        let auth = signedInAuth()
        let refresh = Task { await auth.refreshAfterUnauthorized(rejecting: "old-token") }
        let request = try await nextRequest()
        let body = request.formBody
        request.respond(status: 200, json: freshToken)
        _ = await refresh.value
        #expect(body.contains("client_id=issuing-client"))
        #expect(body.contains("client_secret=issuing-secret"))
    }

    @Test("a client error keeps the user signed in")
    func invalidClientKeepsSignIn() async throws {
        let auth = signedInAuth()
        let refresh = Task { await auth.refreshAfterUnauthorized(rejecting: "old-token") }
        try await nextRequest().respond(status: 401, json: #"{"error":"invalid_client"}"#)
        try await nextRequest().respond(status: 404, json: "")  // the current client's page
        try await nextRequest().respond(status: 401, json: #"{"error":"invalid_client"}"#)
        #expect(await refresh.value == nil)
        #expect(auth.isSignedIn)
        #expect(auth.refreshToken == "refresh-token")
    }

    @Test("a rejected stored client is forgotten and the current client is tried once")
    func rejectedStoredClientFallsBackToTheCurrentOne() async throws {
        let service = "test-auth-refresh-\(UUID().uuidString)"
        let tokenManager = TokenManager(keychainService: service)
        await tokenManager.setClientCredentials(
            YouTubeClientCredentials(clientId: "issuing-client", clientSecret: "issuing-secret"))
        // The current client comes from the fetcher; its page fetch fails here, so it falls back
        // to its built-in pair.
        let auth = signedInAuth(tokenManager: tokenManager)
        let refresh = Task { await auth.refreshAfterUnauthorized(rejecting: "old-token") }
        try await nextRequest().respond(status: 401, json: #"{"error":"invalid_client"}"#)
        let scrape = try await nextRequest()
        #expect(scrape.request.url?.host() == "www.youtube.com")
        scrape.respond(status: 404, json: "")
        let retry = try await nextRequest()
        let body = retry.formBody
        retry.respond(status: 400, json: #"{"error":"unauthorized_client"}"#)
        #expect(await refresh.value == nil)
        #expect(body.contains("refresh_token=refresh-token"))
        #expect(!body.contains("client_id=issuing-client"))
        #expect(auth.isSignedIn)
        #expect(auth.tokenCredentials == nil)
        #expect(TokenManager(keychainService: service).initialSnapshot.clientCredentials == nil)
    }

    @Test("the current client's token replaces the rejected stored client")
    func currentClientSucceedsAfterRejection() async throws {
        let auth = signedInAuth()
        let refresh = Task { await auth.refreshAfterUnauthorized(rejecting: "old-token") }
        try await nextRequest().respond(status: 401, json: #"{"error":"unauthorized_client"}"#)
        try await nextRequest().respond(status: 404, json: "")
        try await nextRequest().respond(status: 200, json: freshToken)
        #expect(await refresh.value == "fresh-token")
        #expect(auth.tokenCredentials != nil)
        #expect(auth.tokenCredentials?.clientId != "issuing-client")
    }

    @Test("a revoked refresh token signs out")
    func invalidGrantSignsOut() async throws {
        let auth = signedInAuth()
        let refresh = Task { await auth.refreshAfterUnauthorized(rejecting: "old-token") }
        try await nextRequest().respond(status: 400, json: #"{"error":"invalid_grant"}"#)
        #expect(await refresh.value == nil)
        #expect(!auth.isSignedIn)
    }

    // MARK: - Account info

    @Test("account info that arrives after sign-out is dropped")
    func accountInfoAfterSignOutIsDropped() async throws {
        let auth = signedInAuth(expiresIn: 3000)
        let fetch = Task { try await auth.fetchUserInfo() }
        let request = try await nextRequest()
        auth.signOut()
        request.respond(status: 200, json: accountsList)
        _ = try? await fetch.value
        #expect(auth.accountName == nil)
        #expect(auth.channels.isEmpty)
    }

    @Test("an error page from the account list is an error")
    func accountListErrorPageThrows() async throws {
        let auth = signedInAuth(expiresIn: 3000)
        let fetch = Task { try await auth.fetchUserInfo() }
        try await nextRequest().respond(status: 500, json: #"{"error":{"code":500}}"#)
        await #expect(throws: (any Error).self) { try await fetch.value }
        auth.signOut()
    }

    // MARK: - Device-code polling

    /// Signed out, waiting for the user to enter a code that expires in `expiresIn` seconds.
    private func signingInAuth(expiresIn: TimeInterval = 600) -> AuthService {
        let auth = signedInAuth()
        auth.signOut()
        auth.pendingActivation = AuthService.ActivationInfo(
            userCode: "ABCD-1234", verificationURL: URL(fileURLWithPath: "/activate"),
            expiresAt: Date().addingTimeInterval(expiresIn))
        return auth
    }

    private func poll(_ auth: AuthService, interval: TimeInterval = 0) -> Task<Void, Never> {
        let creds = YouTubeClientCredentials(clientId: "client", clientSecret: "secret")
        return Task {
            await auth.pollForToken(deviceCode: "device-code", interval: interval, creds: creds, pollImmediately: true)
        }
    }

    @Test("polling stops once the code has expired", .timeLimit(.minutes(1)))
    func pollingStopsAfterExpiry() async {
        let auth = signingInAuth(expiresIn: -1)
        await poll(auth).value
        #expect(GatedTokenURLProtocol.requestCount == 0)
        #expect(auth.pendingActivation == nil)
        #expect(auth.error as? AuthError == .deviceCodeExpired)
    }

    @Test("slow_down lengthens the interval for good", .timeLimit(.minutes(1)))
    func slowDownKeepsTheLongerInterval() async throws {
        let auth = signingInAuth()
        let polling = poll(auth, interval: 5)
        try await nextRequest().respond(status: 400, json: #"{"error":"slow_down"}"#)
        await waitUntil { auth.currentInterval == 10 }
        polling.cancel()
        await polling.value
        auth.cancelSignIn()
    }

    @Test("a failed account fetch after the code was approved doesn't poll again", .timeLimit(.minutes(1)))
    func failedAccountFetchEndsPolling() async throws {
        let auth = signingInAuth()
        let polling = poll(auth)
        try await nextRequest().respond(status: 200, json: #"{"access_token":"new","expires_in":3600}"#)
        try await nextRequest().fail()  // accounts_list
        await polling.value
        #expect(GatedTokenURLProtocol.requestCount == 2)
        #expect(auth.isSignedIn)
        #expect(auth.pendingActivation == nil)
        #expect(auth.pollTask == nil)
        auth.signOut()
    }

    /// Signed in, waiting for the user to enter a code for a new sign-in.
    private func signingInAgainAuth() -> AuthService {
        let auth = signedInAuth()
        auth.pendingActivation = AuthService.ActivationInfo(
            userCode: "ABCD-1234", verificationURL: URL(fileURLWithPath: "/activate"),
            expiresAt: Date().addingTimeInterval(600))
        return auth
    }

    @Test("signing in again replaces the old sign-in, also when its refresh ends later", .timeLimit(.minutes(1)))
    func signingInAgain() async throws {
        let auth = signingInAgainAuth()
        let account = auth.accountGeneration
        let refresh = Task { await auth.refreshIfNeeded() }
        let oldRefresh = try await nextRequest()
        let polling = poll(auth)
        try await nextRequest().respond(
            status: 200, json: #"{"access_token":"new","refresh_token":"new-refresh","expires_in":3600}"#)
        try await nextRequest().respond(status: 200, json: accountsList)
        await polling.value
        oldRefresh.respond(status: 200, json: freshToken)
        await refresh.value
        #expect(auth.accessToken == "new")
        #expect(auth.accountGeneration == account + 1)
        auth.signOut()
    }

    @Test("a refused new sign-in says so, and the old one stays", .timeLimit(.minutes(1)))
    func signingInAgainRefused() async throws {
        let auth = signingInAgainAuth()
        let polling = poll(auth)
        try await nextRequest().respond(status: 403, json: #"{"error":"access_denied"}"#)
        await polling.value
        #expect(auth.error as? AuthError == .cancelled)
        #expect(auth.pendingActivation == nil)
        #expect(auth.accessToken == "old-token")
        auth.signOut()
    }

    @Test("form values escape the characters that are separators in a form body")
    func formEncodeEscapesSeparators() throws {
        let auth = AuthService(
            tokenManager: TokenManager(keychainService: "test-auth-form-\(UUID().uuidString)"),
            notificationCenter: NotificationCenter())
        let body = try #require(auth.formEncode(["secret": "a+b&c=d"]).flatMap { String(data: $0, encoding: .utf8) })
        #expect(body == "secret=a%2Bb%26c%3Dd")
    }
}
