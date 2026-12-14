import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Stream cache invalidation")
@MainActor
struct StreamCacheInvalidationTests {
    @Test("A failure reload drops the cached VisionOS and TV sign-in answers")
    func dropsCachedPlayerAnswers() async {
        let vm = PlaybackViewModel()
        let failure = Result<PlayerInfo, any Error>.failure(URLError(.badServerResponse))
        vm.session.tvCodecInfoFetch = ("cache-1", Task { failure })
        vm.session.tvSignInAdaptive = ("cache-1", nil)

        await vm.invalidateStreamCaches(for: "cache-1")

        #expect(vm.session.tvCodecInfoFetch == nil)
        #expect(vm.session.tvSignInAdaptive == nil)
    }
}
