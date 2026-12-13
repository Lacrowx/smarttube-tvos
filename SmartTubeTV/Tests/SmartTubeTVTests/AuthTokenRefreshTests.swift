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

    static func reset() { pending = AsyncStream<GatedTokenURLProtocol>.makeStream() }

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

@MainActor
private func signedInAuth(expiresIn: TimeInterval = 60) -> AuthService {
    GatedTokenURLProtocol.reset()
    let auth = AuthService(
        tokenManager: TokenManager(keychainService: "test-auth-refresh-\(UUID().uuidString)"),
        notificationCenter: NotificationCenter())
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [GatedTokenURLProtocol.self]
    auth.tokenSession = URLSession(configuration: config)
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

    @Test("a refresh that completes after sign-out does not sign back in")
    func refreshAfterSignOutIsDropped() async throws {
        let auth = signedInAuth()
        let refresh = Task { await auth.refreshAfterUnauthorized() }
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
        let refresh = Task { await auth.refreshAfterUnauthorized() }
        try await nextRequest().respond(status: 200, json: freshToken)
        #expect(await refresh.value == "fresh-token")
    }

    @Test("refreshes use the OAuth client that issued the token")
    func refreshUsesIssuingClient() async throws {
        let auth = signedInAuth()
        let refresh = Task { await auth.refreshAfterUnauthorized() }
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
        let refresh = Task { await auth.refreshAfterUnauthorized() }
        try await nextRequest().respond(status: 401, json: #"{"error":"invalid_client"}"#)
        #expect(await refresh.value == nil)
        #expect(auth.isSignedIn)
        #expect(auth.refreshToken == "refresh-token")
    }

    @Test("a revoked refresh token signs out")
    func invalidGrantSignsOut() async throws {
        let auth = signedInAuth()
        let refresh = Task { await auth.refreshAfterUnauthorized() }
        try await nextRequest().respond(status: 400, json: #"{"error":"invalid_grant"}"#)
        #expect(await refresh.value == nil)
        #expect(!auth.isSignedIn)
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
