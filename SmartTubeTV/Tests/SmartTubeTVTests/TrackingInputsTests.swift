import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - TrackingInputsTests
//
// Most videos play through a stream route that starts the second loading phase itself.
// It used to pass no tracking sources, so every such video reported watch history with
// the signed-out response's URLs, which YouTube does not credit.

@Suite("Tracking inputs kept for the second loading phase")
@MainActor
struct TrackingInputsTests {
    private static let cachedURLs = PlaybackTrackingURLs(
        playbackURL: URL(string: "https://s.youtube.com/api/stats/playback?ei=E&vm=V&of=O")!,
        watchtimeURL: URL(string: "https://s.youtube.com/api/stats/watchtime?ei=E&vm=V&of=O")!)

    @Test("the account-bound request the load starts is kept for that video")
    func requestIsKept() async {
        let vm = PlaybackViewModel()
        let task = await vm.startTrackingURLs(videoId: "video-1", cached: nil)

        #expect(task != nil)
        #expect(vm.trackingInputs(for: "video-1")?.accountBound != nil)
        #expect(vm.trackingInputs(for: "video-1")?.cached == nil)
    }

    @Test("cached URLs are kept and no request is started")
    func cachedURLsAreKept() async {
        let vm = PlaybackViewModel()
        let task = await vm.startTrackingURLs(videoId: "video-1", cached: Self.cachedURLs)

        #expect(task == nil)
        #expect(vm.trackingInputs(for: "video-1")?.cached != nil)
    }

    @Test("another video gets none of them")
    func otherVideoGetsNone() async {
        let vm = PlaybackViewModel()
        _ = await vm.startTrackingURLs(videoId: "video-1", cached: Self.cachedURLs)

        #expect(vm.trackingInputs(for: "video-2") == nil)
    }
}
