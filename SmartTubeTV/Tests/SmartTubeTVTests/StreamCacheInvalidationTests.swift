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

    @Test("A reload of the last video that ends late keeps the next video's answers")
    func keepsAnotherVideosAnswers() async {
        let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
        let failure = Result<PlayerInfo, any Error>.failure(URLError(.badServerResponse))
        vm.session.tvCodecInfoFetch = ("next", Task { failure })
        vm.session.tvSignInAdaptive = ("next", nil)

        await vm.invalidateStreamCaches(for: "last")

        #expect(vm.session.tvCodecInfoFetch?.videoId == "next")
        #expect(vm.session.tvSignInAdaptive?.videoId == "next")
    }
}
