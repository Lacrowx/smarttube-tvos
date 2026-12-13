import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - AuthServiceRetryTests

@Suite("Auth Retry Resilience")
struct AuthServiceRetryTests {

    /// Verifies that InnerTubeAPI is initialised with a URLSession configured for
    /// transient-network resilience: 30 s per-request timeout (NW-4-FIX — Firebase 709b3e91
    /// showed a 2m48s hang at the OS default) and a 60 s resource timeout.
    @Test func innerTubeAPIURLSessionConfiguredForTransientNetworkResilience() async {
        let api = InnerTubeAPI()
        let config = await api.session.configuration
        #expect(config.timeoutIntervalForRequest == 30)
        #expect(config.timeoutIntervalForResource == 60)
        // Offline requests fail at once instead of waiting out the resource timeout.
        #expect(!config.waitsForConnectivity)
    }
}
