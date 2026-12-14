import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Playback route")
struct PlaybackRouteTests {

    @Test(
        "labels match the device log's",
        arguments: [
            (PlaybackRoute(.regular(hls: true)), "primaryHLS"),
            (PlaybackRoute(.regular(hls: false)), "primaryDirect"),
            (PlaybackRoute(.attempt(StreamAttempt(.iOS, .cascade(pass: 1), .hls))), "iOS[1]/HLS"),
            (PlaybackRoute(.av1(blocked: false)), "VisionOS/AV1"),
            (PlaybackRoute(.webM(hdr: true)), "TVSignIn/VP9 HDR"),
        ])
    func labels(route: PlaybackRoute, label: String) {
        #expect(route.description == label)
    }

    @Test("only the TV sign-in routes after a block are shown as blocked-network routes")
    func blockedNetworkRoute() {
        #expect(PlaybackRoute(.av1(blocked: true)).blockedNetworkRoute == .av1)
        #expect(PlaybackRoute(.av1(blocked: false)).blockedNetworkRoute == nil)
        #expect(PlaybackRoute(.webM(hdr: false)).blockedNetworkRoute == .vp9(hdr: false))
        #expect(PlaybackRoute(.regular(hls: true)).blockedNetworkRoute == nil)
    }

    @Test("quality picks cap the AV1 and WebM items in place and reload the others")
    func capsInPlace() {
        #expect(PlaybackRoute(.av1(blocked: false)).capsQualityInPlace)
        #expect(PlaybackRoute(.webM(hdr: false)).capsQualityInPlace)
        #expect(!PlaybackRoute(.regular(hls: true)).capsQualityInPlace)
        #expect(!PlaybackRoute(.attempt(StreamAttempt(.iOS, .firstChoice, .hls))).capsQualityInPlace)
    }
}
