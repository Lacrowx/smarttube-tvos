import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// `didStartPlayback` is the start of every route (the regular path, `attemptURL` and
// `playPreparedItem`); the Simulator can't make a stream item ready without the network, so these
// call it with the item a route would have installed.
// load() writes the shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("Every route starts playback the same way")
    @MainActor
    struct PlaybackStartTests {
        /// The route of an AndroidVR answer in the cascade's first pass.
        private static let fallbackRoute = PlaybackRoute(.attempt(StreamAttempt(.androidVR, .cascade(pass: 1))))

        /// The item a route installs before its start.
        private static func installedItem(in vm: PlaybackViewModel) -> AVPlayerItem {
            let item = AVPlayerItem(asset: AVMutableComposition())
            vm.player.replaceCurrentItem(with: item)
            return item
        }

        @Test("Audio-only mode applies when a fallback route starts")
        func audioOnlyOnFallbackStart() async {
            let api = FakePlaybackAPI()
            let vm = PlaybackFixtures.player(api: api)
            let video = PlaybackFixtures.video("v")
            let info = PlaybackFixtures.streamlessInfo(video.id, from: "AndroidVR")
            vm.currentVideo = video
            vm.playerInfo = info
            vm.isAudioOnlyMode = true

            await vm.didStartPlayback(Self.installedItem(in: vm), video: video, info: info, route: Self.fallbackRoute)

            // The answer has no audio stream, so audio-only asks AndroidVR for one, finds none
            // and goes back to the video.
            #expect(await api.requests.contains("AndroidVR \(video.id)"))
            #expect(!vm.isAudioOnlyMode)
            #expect(vm.isPlaying)
        }

        @Test("A fallback start uses the related videos the load found prefetched")
        func fallbackStartUsesPrefetchedNextInfo() async {
            let api = FakePlaybackAPI()
            let cache = FakePreloadCache()
            let video = PlaybackFixtures.video("v")
            let next = NextInfo(relatedVideos: [PlaybackFixtures.video("related")], likeStatus: .none, chapters: [])
            await cache.preload(
                CachedVideoData(
                    playerInfo: nil, trackingURLs: nil, nextInfo: next, endCards: [], sponsorSegments: nil,
                    deArrowBranding: nil, staleFields: []),
                for: video.id)
            let vm = PlaybackFixtures.player(api: api, cache: cache)
            // No client answers: the load reads the cache and ends with an error.
            vm.load(video: video)
            await vm.session.loadTask?.value

            let info = PlaybackFixtures.streamlessInfo(video.id, from: "AndroidVR")
            await vm.didStartPlayback(Self.installedItem(in: vm), video: video, info: info, route: Self.fallbackRoute)
            await vm.session.phase2Task?.value

            #expect(!(await api.requests.contains("next \(video.id)")))
            #expect(vm.relatedVideos.map(\.id) == ["related"])
        }

        @Test("A second start for the same load leaves the second loading phase alone")
        func phase2RunsOncePerLoad() async {
            let api = FakePlaybackAPI()
            let vm = PlaybackFixtures.player(api: api)
            let video = PlaybackFixtures.video("v")
            let info = PlaybackFixtures.streamlessInfo(video.id, from: "AndroidVR")
            vm.currentVideo = video

            await vm.didStartPlayback(Self.installedItem(in: vm), video: video, info: info, route: Self.fallbackRoute)
            await vm.session.phase2Task?.value
            await vm.didStartPlayback(Self.installedItem(in: vm), video: video, info: info, route: Self.fallbackRoute)
            await vm.session.phase2Task?.value

            #expect(await api.requests.filter { $0 == "next \(video.id)" }.count == 1)
        }

        @Test("Stalls are counted per item")
        func stallsCountedPerItem() async {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            let video = PlaybackFixtures.video("v")
            let info = PlaybackFixtures.streamlessInfo(video.id, from: "AndroidVR")
            vm.currentVideo = video
            vm.session.stallCount = 4
            let item = Self.installedItem(in: vm)

            await vm.didStartPlayback(item, video: video, info: info, route: Self.fallbackRoute)
            #expect(vm.session.stallCount == 0)

            NotificationCenter.default.post(name: AVPlayerItem.playbackStalledNotification, object: item)
            await waitUntil { vm.session.stallCount == 1 }
        }

        @Test("A start records its route, and the next load clears it")
        func startRecordsRoute() async {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            let video = PlaybackFixtures.video("v")
            let info = PlaybackFixtures.streamlessInfo(video.id, from: "AndroidVR")
            vm.currentVideo = video

            await vm.didStartPlayback(Self.installedItem(in: vm), video: video, info: info, route: Self.fallbackRoute)
            #expect(vm.route == Self.fallbackRoute)
            #expect(vm.route?.source == .androidVR)

            vm.load(video: PlaybackFixtures.video("next"))
            #expect(vm.route == nil)
            await vm.session.loadTask?.value
        }
    }
}
