import Foundation
import MediaPlayer
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// The player's title with DeArrow on: looked up by the player itself, whether or not the video
// was prefetched or its card shown, and passed on to Now Playing.

private final class CommunityTitleURLProtocol: URLProtocol, @unchecked Sendable {
    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let body = Data(
            #"{"v1":{"titles":[{"title":"What happens","original":false,"votes":1,"locked":false}]}}"#.utf8)
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("DeArrow title in the player", .serialized)
@MainActor
struct DeArrowPlayerTitleTests {
    private func player(deArrow isOn: Bool, api: FakePlaybackAPI) -> PlaybackViewModel {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CommunityTitleURLProtocol.self]
        var settings = AppSettings()
        settings.historyState = .disabled
        settings.sponsorBlockEnabled = false
        settings.deArrowEnabled = isOn
        return PlaybackViewModel(
            api: api, preloadCache: FakePreloadCache(),
            deArrow: DeArrowService(session: URLSession(configuration: configuration)), settings: settings)
    }

    @Test("A video that wasn't prefetched gets its community title, in Now Playing too", .timeLimit(.minutes(1)))
    func titleWithoutPrefetch() async {
        let api = FakePlaybackAPI()
        await api.hold("iOS v1")
        let vm = player(deArrow: true, api: api)
        vm.load(video: PlaybackFixtures.video("v1"))
        await waitUntil { vm.displayTitle == "What happens" }

        #expect(vm.displayTitle == "What happens")
        #expect(vm.nowPlayingInfoCache[MPMediaItemPropertyTitle] as? String == "What happens")
        vm.stop()
        await api.release("iOS v1")
    }

    @Test("With DeArrow off the title stays, also for a video that has a community title")
    func offKeepsTitle() {
        let vm = player(deArrow: false, api: FakePlaybackAPI())
        var video = PlaybackFixtures.video("v1")
        video.deArrowTitle = "What happens"
        vm.currentVideo = video

        #expect(vm.displayTitle == "Title v1")
    }
}
