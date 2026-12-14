import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - FEShortsClientRegressionTests
//
// Regression tests for task #96: the device-code OAuth token is bound to TVHTML5, and
// YouTube answers HTTP 400 when it comes with a WEB client body. fetchShorts and
// fetchShortsMore now page through the signed-out WEB "#shorts" search, so they must never
// send the TV token.
//
// These tests intercept the outgoing URLRequest via URLProtocol.

// MARK: - URLProtocol helper

/// Intercepts the first outgoing POST request and captures its JSON body.
/// Returns HTTP 400 so the caller's network path fails fast.
private final class BodyCapturingURLProtocol: URLProtocol, @unchecked Sendable {

    nonisolated(unsafe) static var capturedBody: Data?
    nonisolated(unsafe) static var capturedAuthorization: String?

    override class func canInit(with request: URLRequest) -> Bool {
        request.httpMethod == "POST"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        // URLSession converts httpBody to httpBodyStream before handing the request
        // to URLProtocol; httpBody is always nil here.
        // Only capture the FIRST request — fetchShorts falls back to a second search
        // request when the primary browse fails, and we must not let it overwrite
        // the FEshorts browse body we already captured.
        if BodyCapturingURLProtocol.capturedBody == nil {
            BodyCapturingURLProtocol.capturedAuthorization = request.value(forHTTPHeaderField: "Authorization")
            if let stream = request.httpBodyStream {
                stream.open()
                var body = Data()
                let bufferSize = 4096
                let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
                defer {
                    buffer.deallocate()
                    stream.close()
                }
                // Use read-until-zero rather than hasBytesAvailable; the latter
                // can return false prematurely for in-memory streams.
                while true {
                    let count = stream.read(buffer, maxLength: bufferSize)
                    if count <= 0 { break }
                    body.append(buffer, count: count)
                }
                BodyCapturingURLProtocol.capturedBody = body
            } else if let bodyData = request.httpBody {
                // Fallback: some configurations pass the body directly in httpBody.
                BodyCapturingURLProtocol.capturedBody = bodyData
            }
        }

        // Reply with a minimal HTTP 400 response so the API call fails fast.
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 400,
            httpVersion: "HTTP/1.1",
            headerFields: nil
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - Tests

@Suite("FEshorts uses TV client — Regression #96", .serialized)
struct FEShortsClientRegressionTests {

    // MARK: - Helpers

    /// Returns an `InnerTubeAPI` wired to `BodyCapturingURLProtocol` via an ephemeral
    /// `URLSession`. This avoids polluting the global URLProtocol registry.
    private func makeTestAPI(authToken: String) -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BodyCapturingURLProtocol.self]
        let session = URLSession(configuration: config)
        return InnerTubeAPI(authToken: authToken, session: session)
    }

    // MARK: - fetchShorts

    /// Verifies that fetchShorts never pairs the TV OAuth token with a WEB body.
    ///
    /// #96 was a WEB client body sent with the device-code Bearer token (bound to
    /// TVHTML5), which YouTube rejects with HTTP 400. Since FEshorts was dropped
    /// (2026-05-24) fetchShorts uses the unauthenticated WEB search, so the request
    /// must carry no Bearer token; a TVHTML5 body may carry one.
    @Test("fetchShorts never sends the TV OAuth token with a WEB client body")
    func fetchShortsNeverSendsTVTokenWithWebClient() async throws {
        BodyCapturingURLProtocol.capturedBody = nil
        BodyCapturingURLProtocol.capturedAuthorization = nil
        let api = makeTestAPI(authToken: "fake-tv-oauth-token")

        // The call will throw (HTTP 400 from BodyCapturingURLProtocol), which is expected.
        _ = try? await api.fetchShorts()

        let bodyData = try #require(
            BodyCapturingURLProtocol.capturedBody,
            "URLProtocol should have captured the POST body"
        )
        let json = try #require(
            try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
            "Request body must be valid JSON"
        )

        let context = json["context"] as? [String: Any]
        let clientName = (context?["client"] as? [String: Any])?["clientName"] as? String
        let sentBearer = BodyCapturingURLProtocol.capturedAuthorization?.hasPrefix("Bearer ") == true

        #expect(
            clientName == "TVHTML5" || !sentBearer,
            """
            fetchShorts sent the TV OAuth Bearer token with clientName=\(String(describing: clientName)).
            Only the TVHTML5 client accepts that token; any other client returns HTTP 400.
            """
        )
    }

    // MARK: - fetchShortsMore

    /// `fetchShorts` pages through a "#shorts" search, so its tokens go back to the
    /// signed-out WEB search, untagged, and never with the TV token.
    @Test("fetchShortsMore continues the #shorts search without the TV token")
    func fetchShortsMoreContinuesSearch() async throws {
        BodyCapturingURLProtocol.capturedBody = nil
        BodyCapturingURLProtocol.capturedAuthorization = nil
        let api = makeTestAPI(authToken: "fake-tv-oauth-token")

        _ = try? await api.fetchShortsMore(continuationToken: "srch:test-continuation-token-12345")

        let bodyData = try #require(BodyCapturingURLProtocol.capturedBody)
        let json = try #require(try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        let client = (json["context"] as? [String: Any])?["client"] as? [String: Any]
        #expect(client?["clientName"] as? String == "WEB")
        #expect(json["continuation"] as? String == "test-continuation-token-12345")
        #expect(BodyCapturingURLProtocol.capturedAuthorization == nil)
    }
}
