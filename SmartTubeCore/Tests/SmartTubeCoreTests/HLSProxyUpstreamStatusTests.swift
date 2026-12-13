import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - HLSProxyUpstreamStatusTests
//
// The HLS proxy must hand an upstream HTTP error to AVPlayer as a URL error, never as a
// successful playlist, so the quality recovery can recognise a refused manifest.

@Suite("HLS proxy upstream status")
struct HLSProxyUpstreamStatusTests {

    @Test(arguments: [200, 204, 206, 302, 399])
    func successStatus_isServed(status: Int) {
        #expect(hlsProxyUpstreamError(statusCode: status) == nil)
    }

    @Test func forbidden_mapsToThe403Recovery() throws {
        let error = try #require(hlsProxyUpstreamError(statusCode: 403))
        #expect(error.domain == NSURLErrorDomain)
        guard case .retry403Recovery = qualityRecoveryAction(for: error, quality: .auto, hasAppliedH264Cap: false)
        else {
            Issue.record("a 403 from the proxy must reach the 403 recovery")
            return
        }
    }

    @Test(arguments: [400, 404, 410, 429, 500, 503])
    func otherErrors_areBadServerResponses(status: Int) throws {
        let error = try #require(hlsProxyUpstreamError(statusCode: status))
        #expect(error.domain == NSURLErrorDomain)
        #expect(error.code == NSURLErrorBadServerResponse)
    }
}
