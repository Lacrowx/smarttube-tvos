import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// Loads videos against fake clients and checks which answer the player takes. The answers carry
// no stream the Simulator could play (it decodes no VP9/AV1): these tests check selection only.
// load() writes the shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("Playback fallback cascade scenarios")
    @MainActor
    struct PlaybackCascadeScenarioTests {
        private let videoId = "cascade"

        /// The request key `FakePlaybackAPI` records for a fallback source.
        private func request(_ source: FallbackSource) -> String {
            let client: FakePlaybackAPI.Client =
                switch source {
                case .visionOS: .visionOS
                case .iOSGoogleApp: .iOSGoogleApp
                case .iOSProducer: .iOSProducer
                case .androidVR: .androidVR
                case .iOS: .iOS
                case .androidProgressive: .android
                }
            return "\(client.rawValue) \(videoId)"
        }

        @Test("An iOS answer without stream URLs is replaced by VisionOS's, asked once and not cached")
        func iOSWithoutURLsUsesVisionOS() async {
            let api = FakePlaybackAPI()
            let cache = FakePreloadCache()
            await api.answer(.iOS, with: .failure(APIError.missingStreamURLs))
            await api.answer(.visionOS, with: .success(PlaybackFixtures.streamlessInfo(videoId, from: "VisionOS")))
            let vm = PlaybackFixtures.player(api: api, cache: cache)

            vm.load(video: PlaybackFixtures.video(videoId))
            await vm.session.loadTask?.value

            #expect(vm.playerInfo?.video.title == "VisionOS")
            #expect(Array(await api.requests.prefix(2)) == ["iOS \(videoId)", "VisionOS \(videoId)"])
            // The cascade's VisionOS step reuses that answer instead of asking again.
            #expect(await api.requests.filter { $0.hasPrefix("VisionOS") }.count == 1)
            // A cached answer is played as an iOS one, so VisionOS's must not be stored.
            #expect(await cache.storedPlayerInfoIds.isEmpty)
        }

        @Test("When iOS sends no URLs and VisionOS fails, the cascade asks the other clients instead of failing")
        func visionOSFailureRunsTheCascade() async {
            let api = FakePlaybackAPI()
            await api.answer(.iOS, with: .failure(APIError.missingStreamURLs))
            await api.answer(.visionOS, with: .failure(APIError.unavailable("refused")))
            let vm = PlaybackFixtures.player(api: api)

            vm.load(video: PlaybackFixtures.video(videoId))
            await vm.session.loadTask?.value
            await vm.session.exhaustiveRetryTask?.value

            // The cascade's VisionOS step reuses the failed answer instead of asking again.
            let cascade = FallbackCascade.sources.dropFirst().map(request)
            #expect(await api.requests == ["iOS \(videoId)", "VisionOS \(videoId)"] + cascade)
            #expect(vm.session.retryAttempts == 1)
        }

        @Test("A blocked network while signed in plays through the TV sign-in and asks no other client")
        func blockedSignedInUsesTVSignIn() async {
            let api = FakePlaybackAPI()
            let cache = FakePreloadCache()
            await api.answer(.iOS, with: .failure(APIError.ipBlocked("blocked")))
            await api.answer(.tvSignIn, with: .success(PlaybackFixtures.streamlessInfo(videoId, from: "TVSignIn")))
            let vm = PlaybackFixtures.player(api: api, cache: cache)
            vm.hasAuthToken = true
            vm.tvSignInFormatsForTesting = { id in
                try? await api.fetchPlayerInfo(videoId: id, client: .tvSamsung(signatureTimestamp: 0))
            }

            vm.load(video: PlaybackFixtures.video(videoId))
            await vm.session.loadTask?.value

            #expect(vm.playerInfo?.video.title == "TVSignIn")
            #expect(vm.session.signedInWithoutHLS)
            #expect(await api.requests == ["iOS \(videoId)", "TVSignIn \(videoId)"])
            #expect(await cache.pausedForNetworkBlock)
            #expect(await cache.storedPlayerInfoIds.isEmpty)
            #expect(!vm.isLoading)
        }

        @Test("A replaced video's TV sign-in answer marks nothing on the next video")
        func replacedLoadsTVSignInLeavesNextAlone() async {
            let api = FakePlaybackAPI()
            let next = PlaybackFixtures.video("next")
            await api.answer(.iOS, for: videoId, with: .failure(APIError.ipBlocked("blocked")))
            await api.answer(.tvSignIn, with: .success(PlaybackFixtures.streamlessInfo(videoId, from: "TVSignIn")))
            await api.answer(.iOS, for: next.id, with: .success(PlaybackFixtures.streamlessInfo(next.id, from: "iOS")))
            await api.hold("TVSignIn \(videoId)")
            let vm = PlaybackFixtures.player(api: api)
            vm.hasAuthToken = true
            vm.tvSignInFormatsForTesting = { id in
                try? await api.fetchPlayerInfo(videoId: id, client: .tvSamsung(signatureTimestamp: 0))
            }
            vm.load(video: PlaybackFixtures.video(videoId))
            let replacedLoad = vm.session.loadTask
            await api.requestArrived("TVSignIn \(videoId)")

            vm.load(video: next)
            await vm.session.loadTask?.value
            await api.release("TVSignIn \(videoId)")
            await replacedLoad?.value

            #expect(vm.playerInfo?.video.title == "iOS")
            #expect(!vm.session.signedInWithoutHLS)
            #expect(vm.session.tvSignInAdaptive == nil)
        }

        @Test("A blocked network while signed out is reported at once, with no further request")
        func blockedSignedOutReportsBlock() async {
            let api = FakePlaybackAPI()
            let cache = FakePreloadCache()
            await api.answer(.iOS, with: .failure(APIError.ipBlocked("blocked")))
            let vm = PlaybackFixtures.player(api: api, cache: cache)

            vm.load(video: PlaybackFixtures.video(videoId))
            await vm.session.loadTask?.value

            guard case .ipBlocked = vm.error as? APIError else {
                Issue.record("expected the block to be shown, got \(String(describing: vm.error))")
                return
            }
            #expect(await api.requests == ["iOS \(videoId)"])
            #expect(await cache.pausedForNetworkBlock)
            #expect(!vm.isLoading)
        }

        @Test("When every client fails, each is asked once in cascade order, then the error shows")
        func everySourceFailsShowsError() async throws {
            let api = FakePlaybackAPI()
            // Only a muxed file and no HLS: the regular path hands over to the cascade.
            let muxed = VideoFormat(
                label: "360p", width: 640, height: 360, fps: 30,
                mimeType: "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"",
                url: try #require(URL(string: "https://example.invalid/muxed.mp4")))
            let iOSInfo = PlayerInfo(
                video: PlaybackFixtures.video(videoId), formats: [muxed], hlsURL: nil, dashURL: nil,
                captionTracks: [], trackingURLs: nil, endCards: [])
            await api.answer(.iOS, with: .success(iOSInfo))
            let vm = PlaybackFixtures.player(api: api)

            vm.load(video: PlaybackFixtures.video(videoId))
            await vm.session.loadTask?.value

            let expected = ["iOS \(videoId)"] + FallbackCascade.sources.map(request)
            #expect(await api.requests == expected)
            #expect(vm.session.retryAttempts == 1)
            guard case .unavailable = vm.error as? APIError else {
                Issue.record("expected the unplayable error, got \(String(describing: vm.error))")
                return
            }
            #expect(!vm.isLoading)
            #expect(vm.retryStatusMessage == nil)
            #expect(vm.player.currentItem == nil)
        }

        @Test("A cascade out of time asks no further client and shows the error")
        func cascadePastDeadlineStops() async {
            let api = FakePlaybackAPI()
            let vm = PlaybackFixtures.player(api: api)
            let video = PlaybackFixtures.video(videoId)
            vm.currentVideo = video
            vm.fallbackCascadeDeadline = .zero

            await vm.exhaustiveRetry(video: video, originalError: nil)

            #expect(await api.requests == [request(FallbackCascade.sources[0])])
            guard case .unavailable = vm.error as? APIError else {
                Issue.record("expected the unplayable error, got \(String(describing: vm.error))")
                return
            }
            #expect(!vm.isLoading)
        }

        @Test("A block that only the fallback cascade meets plays through the TV sign-in too")
        func blockInCascadeUsesTVSignIn() async {
            let api = FakePlaybackAPI()
            let cache = FakePreloadCache()
            await api.answer(.visionOS, with: .failure(APIError.ipBlocked("blocked")))
            await api.answer(.tvSignIn, with: .success(PlaybackFixtures.streamlessInfo(videoId, from: "TVSignIn")))
            let vm = PlaybackFixtures.player(api: api, cache: cache)
            vm.hasAuthToken = true
            vm.tvSignInFormatsForTesting = { id in
                try? await api.fetchPlayerInfo(videoId: id, client: .tvSamsung(signatureTimestamp: 0))
            }

            let video = PlaybackFixtures.video(videoId)
            vm.currentVideo = video

            await vm.exhaustiveRetry(video: video, originalError: nil)

            #expect(await api.requests == ["VisionOS \(videoId)", "TVSignIn \(videoId)"])
            #expect(await cache.pausedForNetworkBlock)
            #expect(vm.session.answerSource == .tvSignIn)
        }

        @Test("A VisionOS block after iOS answered this load asks the other clients")
        func visionOSBlockAfterIOSAnswerRunsCascade() async {
            let api = FakePlaybackAPI()
            await api.answer(.visionOS, with: .failure(APIError.ipBlocked("blocked")))
            let vm = PlaybackFixtures.player(api: api)
            let video = PlaybackFixtures.video(videoId)
            vm.currentVideo = video
            vm.session.answerSource = .iOS

            await vm.exhaustiveRetry(video: video, originalError: nil)

            #expect(await api.requests == FallbackCascade.sources.map(request))
            guard case .unavailable = vm.error as? APIError else {
                Issue.record("expected the unplayable error, got \(String(describing: vm.error))")
                return
            }
        }

        @Test("A load replaced by a second one never applies its answer")
        func supersededLoadIsDiscarded() async {
            let api = FakePlaybackAPI()
            let first = PlaybackFixtures.video("first")
            let second = PlaybackFixtures.video("second")
            await api.answer(
                .iOS, for: first.id, with: .success(PlaybackFixtures.streamlessInfo(first.id, from: "first")))
            await api.answer(
                .iOS, for: second.id, with: .success(PlaybackFixtures.streamlessInfo(second.id, from: "second")))
            await api.hold("iOS \(first.id)")
            let vm = PlaybackFixtures.player(api: api)

            vm.load(video: first)
            let firstLoad = vm.session.loadTask
            await api.requestArrived("iOS \(first.id)")
            vm.load(video: second)
            await vm.session.loadTask?.value
            let secondError = vm.error.map { String(describing: $0) }

            await api.release("iOS \(first.id)")
            await firstLoad?.value

            #expect(vm.currentVideo?.id == second.id)
            #expect(vm.playerInfo?.video.title == "second")
            #expect(vm.error.map { String(describing: $0) } == secondError)
            #expect(!vm.isLoading)
        }
    }
}
