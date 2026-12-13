import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Fallback cascade")
struct FallbackCascadeTests {

    @Test("signed out: VisionOS, AndroidVR, iOS, then the Android progressive file")
    func signedOutOrder() {
        #expect(FallbackCascade.sources(signedIn: false) == [.visionOS, .androidVR, .iOS, .androidProgressive])
    }

    @Test("signed in: the TV client comes after AndroidVR and before iOS")
    func signedInOrder() {
        #expect(
            FallbackCascade.sources(signedIn: true) == [
                .visionOS, .androidVR, .signedInTV, .iOS, .androidProgressive,
            ])
    }

    @Test("a blocked-network answer stops the cascade; other errors do not")
    func blockedNetworkStops() {
        #expect(FallbackCascade.stopsCascade(APIError.ipBlocked("blocked")))
        #expect(!FallbackCascade.stopsCascade(APIError.unavailable("no stream")))
        #expect(!FallbackCascade.stopsCascade(URLError(.timedOut)))
    }

    @Test("only a network error earns a second pass, and only one")
    func secondPassOnlyAfterNetworkError() {
        #expect(FallbackCascade.isNetworkError(URLError(.notConnectedToInternet)))
        #expect(!FallbackCascade.isNetworkError(APIError.unavailable("no stream")))
        #expect(FallbackCascade.runsAnotherPass(after: 1, sawNetworkError: true))
        #expect(!FallbackCascade.runsAnotherPass(after: 1, sawNetworkError: false))
        #expect(!FallbackCascade.runsAnotherPass(after: FallbackCascade.maxPasses, sawNetworkError: true))
    }

    @Test("the retry text counts the passes that can actually run")
    func statusText() {
        #expect(FallbackCascade.statusMessage(pass: 1) == "Trying alternative sources\u{2026}")
        #expect(FallbackCascade.statusMessage(pass: 2) == "Retrying (2/2)\u{2026}")
    }
}
