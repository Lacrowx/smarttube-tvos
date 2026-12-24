import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// `didStartPlayback` is the start of every route (the regular path and
// `play(_:for:)`); the Simulator can't make a stream item ready without the network, so these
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

        @Test("Audio-only mode starts where the load resumes, not at the top")
        func audioOnlyStartKeepsResumePosition() async throws {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            let video = PlaybackFixtures.video("v")
            let audio = VideoFormat(
                label: "audio", width: 0, height: 0, fps: 0, mimeType: "audio/mp4; codecs=\"mp4a.40.2\"",
                url: try PlaybackFixtures.localAudioFile(seconds: 40))
            let info = PlayerInfo(
                video: video, formats: [audio], hlsURL: nil, dashURL: nil, captionTracks: [], trackingURLs: nil,
                endCards: [])
            vm.currentVideo = video
            vm.playerInfo = info
            vm.isAudioOnlyMode = true
            // The load found a saved position that the video item hasn't applied yet.
            vm.session.savedPositionToRestore = 30

            await vm.didStartPlayback(Self.installedItem(in: vm), video: video, info: info, route: Self.fallbackRoute)

            #expect(vm.route?.audioOnly == true)
            // Playing from the top would pass 1 s long before 30 s.
            await waitUntil { vm.currentTime >= 1 }
            #expect(vm.currentTime >= 30)
            // The audio stream took the position over: nothing applies it again later.
            #expect(vm.session.savedPositionToRestore == nil)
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
            // The empty item can end at once, and autoplay would go on to "related".
            vm.settings.whenVideoEnds = .stop
            // No client answers: the load reads the cache and ends with an error.
            vm.load(video: video)
            await vm.session.loadTask?.value

            let info = PlaybackFixtures.streamlessInfo(video.id, from: "AndroidVR")
            await vm.didStartPlayback(Self.installedItem(in: vm), video: video, info: info, route: Self.fallbackRoute)
            await vm.session.phase2Task?.value

            #expect(!(await api.requests.contains("next \(video.id)")))
            #expect(vm.relatedVideos.map(\.id) == ["related"])
        }

        @Test("With More 4K Badges, a prefetched answer shows the account's related videos")
        func moreResolutionBadges() async {
            let cache = FakePreloadCache()
            let video = PlaybackFixtures.video("v")
            let next = NextInfo(
                relatedVideos: [PlaybackFixtures.video("related")], likeStatus: .none, chapters: [],
                accountRelatedVideos: [PlaybackFixtures.video("marked")])
            await cache.preload(
                CachedVideoData(
                    playerInfo: nil, trackingURLs: nil, nextInfo: next, endCards: [], sponsorSegments: nil,
                    deArrowBranding: nil, staleFields: []),
                for: video.id)
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI(), cache: cache)
            vm.settings.moreResolutionBadges = true
            // The empty item can end at once, and autoplay would go on to "marked".
            vm.settings.whenVideoEnds = .stop
            vm.load(video: video)
            await vm.session.loadTask?.value

            let info = PlaybackFixtures.streamlessInfo(video.id, from: "AndroidVR")
            await vm.didStartPlayback(Self.installedItem(in: vm), video: video, info: info, route: Self.fallbackRoute)
            await vm.session.phase2Task?.value

            #expect(vm.relatedVideos.map(\.id) == ["marked"])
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

        @Test("Chapters missing from a stale cached answer come with the fresh one", .timeLimit(.minutes(1)))
        func staleChaptersAreReplaced() async {
            let api = FakePlaybackAPI()
            let cache = FakePreloadCache()
            let video = PlaybackFixtures.video("v")
            await api.answerNext(
                with: NextInfo(
                    relatedVideos: [], likeStatus: .none, chapters: [Chapter(title: "Intro", startTime: 0)]))
            await cache.preload(
                CachedVideoData(
                    playerInfo: nil, trackingURLs: nil,
                    nextInfo: NextInfo(
                        relatedVideos: [PlaybackFixtures.video("related")], likeStatus: .none, chapters: []),
                    endCards: [], sponsorSegments: nil, deArrowBranding: nil, staleFields: [.nextInfo]),
                for: video.id)
            let vm = PlaybackFixtures.player(api: api, cache: cache)
            // The empty item can end at once, and autoplay would go on to "related".
            vm.settings.whenVideoEnds = .stop
            vm.load(video: video)
            await vm.session.loadTask?.value

            let info = PlaybackFixtures.streamlessInfo(video.id, from: "AndroidVR")
            await vm.didStartPlayback(Self.installedItem(in: vm), video: video, info: info, route: Self.fallbackRoute)

            await waitUntil { !vm.chapters.isEmpty }
            #expect(vm.chapters.map(\.title) == ["Intro"])
            #expect(vm.relatedVideos.map(\.id) == ["related"])
        }

        @Test("Fresh end cards replace a stale cached list for the playing video", .timeLimit(.minutes(1)))
        func staleEndCardsAreReplaced() async {
            let api = FakePlaybackAPI()
            let cache = FakePreloadCache()
            let video = PlaybackFixtures.video("v")
            let card = EndCard(
                id: "card", style: .video, videoId: "next", title: "Next", thumbnailURL: nil, left: 0, top: 0,
                width: 30, aspectRatio: 16 / 9, startMs: 1000, endMs: 5000)
            await api.answerEndCards(with: [card])
            await cache.preload(
                CachedVideoData(
                    playerInfo: nil, trackingURLs: nil, nextInfo: nil, endCards: [], sponsorSegments: nil,
                    deArrowBranding: nil, staleFields: [.endCards]),
                for: video.id)
            let vm = PlaybackFixtures.player(api: api, cache: cache)
            vm.load(video: video)
            await vm.session.loadTask?.value

            let info = PlaybackFixtures.streamlessInfo(video.id, from: "AndroidVR")
            await vm.didStartPlayback(Self.installedItem(in: vm), video: video, info: info, route: Self.fallbackRoute)
            await vm.session.phase2Task?.value

            await waitUntil { vm.endCards.map(\.id) == ["card"] }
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

        @Test("The reload of a video whose item failed while paused leaves it paused")
        func pausedFailureReloadStaysPaused() async {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            let video = PlaybackFixtures.video("v")
            let info = PlaybackFixtures.streamlessInfo(video.id, from: "AndroidVR")
            vm.currentVideo = video
            let failed = Self.installedItem(in: vm)
            vm.playingItem = failed

            vm.recoverFromPlaybackFailure(of: failed, error: nil, trigger: "item failed", wasPlaying: false)
            vm.session.exhaustiveRetryTask?.cancel()
            await vm.didStartPlayback(Self.installedItem(in: vm), video: video, info: info, route: Self.fallbackRoute)

            #expect(!vm.isPlaying)
            #expect(vm.player.rate == 0)
            // The next start (a new load or a later reload) plays as usual.
            #expect(!vm.session.startsPaused)
        }

        @Test("A source whose stream fails again after a reload is skipped by the next reload")
        func refusedSourceIsSkipped() async {
            let api = FakePlaybackAPI()
            let vm = PlaybackFixtures.player(api: api)
            let video = PlaybackFixtures.video("v")
            vm.currentVideo = video
            let visionOS = PlaybackRoute(.attempt(StreamAttempt(.visionOS, .firstChoice, .hls)))

            // Fails mid-play, reloads (no client answers here), and fails again on VisionOS.
            for _ in 0..<2 {
                let failed = Self.installedItem(in: vm)
                vm.playingItem = failed
                vm.route = visionOS
                vm.recoverFromPlaybackFailure(of: failed, error: nil, trigger: "failed to play to end")
                await vm.session.exhaustiveRetryTask?.value
            }

            let asked = await api.requests.filter { $0.hasSuffix(" \(video.id)") }
            // The first reload asks VisionOS again, with fresh URLs; the second one doesn't.
            #expect(asked.filter { $0 == "VisionOS \(video.id)" }.count == 1)
            #expect(asked.filter { $0 == "iOSGoogleApp \(video.id)" }.count == 2)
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
