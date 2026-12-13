import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// MARK: - RouteHelperReleaseTests
//
// When another route's item becomes current for the same video, the WebM remux server stops
// and the AV1 playlist loader is released; the item's own helper stays.

@Suite("Route helper release")
@MainActor
struct RouteHelperReleaseTests {

    private func idleServer() -> WebMRemuxServer {
        let audio = WebMRemuxServer.Audio(
            url: URL(string: "https://example.invalid/audio")!,
            index: DASHSegmentIndex(initLength: 0, segments: []), codec: "mp4a.40.2")
        return WebMRemuxServer(variants: [], audio: audio, userAgent: "test")
    }

    @Test func anotherRoutesItemStopsTheServerAndReleasesTheLoader() {
        let vm = PlaybackViewModel()
        vm.webMRemuxServer = idleServer()
        vm.av1PlaylistLoader = InMemoryPlaylistLoader(playlists: [:])
        vm.releaseRouteHelpers(notServing: AVPlayerItem(url: URL(string: "https://example.invalid/hls.m3u8")!))
        #expect(vm.webMRemuxServer == nil)
        #expect(vm.av1PlaylistLoader == nil)
    }

    @Test func theLoadersOwnItemKeepsIt() throws {
        let vm = PlaybackViewModel()
        let loader = InMemoryPlaylistLoader(playlists: ["master.m3u8": "#EXTM3U\n"])
        vm.av1PlaylistLoader = loader
        let asset = try #require(loader.makeAsset(multivariantName: "master.m3u8"))
        vm.releaseRouteHelpers(notServing: AVPlayerItem(asset: asset))
        #expect(vm.av1PlaylistLoader === loader)
    }
}
