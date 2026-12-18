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
        let task = await vm.startTrackingURLs(for: vm.session, cached: nil)

        #expect(task != nil)
        #expect(vm.session.trackingInputs?.accountBound != nil)
        #expect(vm.session.trackingInputs?.cached == nil)
    }

    @Test("cached URLs are kept and no request is started")
    func cachedURLsAreKept() async {
        let vm = PlaybackViewModel()
        let task = await vm.startTrackingURLs(for: vm.session, cached: Self.cachedURLs)

        #expect(task == nil)
        #expect(vm.session.trackingInputs?.cached != nil)
    }

    @Test("the next load gets none of them")
    func nextLoadGetsNone() async {
        let vm = PlaybackViewModel()
        _ = await vm.startTrackingURLs(for: vm.session, cached: Self.cachedURLs)

        vm.load(video: PlaybackFixtures.video("video-2"))
        #expect(vm.session.trackingInputs == nil)
    }
}
