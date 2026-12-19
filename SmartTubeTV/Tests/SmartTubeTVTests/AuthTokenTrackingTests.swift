import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// The player gets the token again on every way back to it, and for every Short.
@Suite("The player's tracking URLs when the sign-in token changes")
@MainActor
struct AuthTokenTrackingTests {
    private static let urls = PlaybackTrackingURLs(
        playbackURL: URL(string: "https://s.youtube.com/api/stats/playback?ei=E&vm=V&of=O")!,
        watchtimeURL: URL(string: "https://s.youtube.com/api/stats/watchtime?ei=E&vm=V&of=O")!)

    /// Whether the playing video's watch history still has its tracking URLs after `token` came.
    private func keepsURLs(after token: String?) async -> Bool {
        let api = FakePlaybackAPI()
        let vm = PlaybackFixtures.player(api: api)
        vm.updateAuthToken("first")
        _ = vm.tracker.transition(to: "v", cpn: "cpn", flushPosition: 0, flushDuration: 0)
        vm.tracker.setTrackingURLs(Self.urls)

        vm.updateAuthToken(token)
        await vm.tracker.checkpoint(position: 10, duration: 100)

        return await api.startedWith.map { $0 != nil } == [true]
    }

    @Test("They stay with the same token and with a refreshed one", arguments: ["first", "refreshed"])
    func tokenRefreshed(token: String) async {
        #expect(await keepsURLs(after: token))
    }

    @Test("They go with the sign-in")
    func signedOut() async {
        #expect(await !keepsURLs(after: nil))
    }
}
