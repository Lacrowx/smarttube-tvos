import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// Whole files issued to this network's IPv4 address: every way to play them loads them through the
// local server, the app's own requests included.
extension CurrentQueueStoreSharedSuites {
    @Suite("Files over IPv4", .timeLimit(.minutes(1)))
    @MainActor
    struct IPv4FilesTests {
        private let videoId = "ipv4-files"

        /// A player on an answer with `formats`, all of them only served over IPv4; its items and tracks
        /// load for real.
        private func player(_ formats: [VideoFormat], hls: URL? = nil) async -> PlaybackViewModel {
            let api = FakePlaybackAPI()
            await api.onlyOverIPv4 { $0.host()?.hasSuffix(".googlevideo.com") == true }
            await api.answer(.iOS, for: videoId, with: ScriptedMedia.answer(videoId, formats: formats, hls: hls))
            let vm = PlaybackFixtures.player(api: api, environment: PlaybackEnvironment(http: http))
            vm.player.isMuted = true
            return vm
        }

        private let http = ScriptedMediaHTTP()

        /// Until `item` is ready or has failed: its status isn't observable, so `waitUntil` can't wait for it.
        private func settled(_ item: AVPlayerItem) async {
            for await status in item.statusStream(timeout: .seconds(30)) where status != .unknown { break }
        }

        /// The file `name` in `Media`, on a stream server that answers only over IPv4.
        private func served(_ name: String) throws -> URL {
            let url = try #require(URL(string: "https://rr4---sn-aaaa.googlevideo.com/videoplayback/\(name)"))
            http.answer(url, status: 206, with: try ScriptedMedia.data(name))
            return url
        }

        @Test("Separate video and audio files play")
        func composition() async throws {
            let vm = await player([
                ScriptedMedia.h264(1080, url: try served("video.mp4")),
                ScriptedMedia.audio(url: try served("audio.m4a")),
            ])
            vm.load(video: PlaybackFixtures.video(videoId))
            await vm.session.loadTask?.value

            #expect(vm.route?.description == "iOS")
            #expect(vm.player.currentItem?.status == .readyToPlay)
            #expect(vm.session.stream?.ipv4Server != nil)
            vm.close()
        }

        @Test("A quality picked for them plays too")
        func pickedQuality() async throws {
            let vm = await player([
                ScriptedMedia.h264(1080, url: try served("video.mp4")),
                ScriptedMedia.audio(url: try served("audio.m4a")),
            ])
            vm.load(video: PlaybackFixtures.video(videoId))
            await vm.session.loadTask?.value
            let first = try #require(vm.player.currentItem)

            vm.selectFormat(vm.availableFormats.first)
            await vm.session.work[.qualitySwitch]?.value
            await waitUntil { !vm.isQualityChangePending }
            await settled(try #require(vm.player.currentItem))

            #expect(vm.player.currentItem !== first)
            #expect(vm.player.currentItem?.status == .readyToPlay)
            #expect(vm.selectedFormat?.height == 1080)
            vm.close()
        }

        @Test("The progressive file plays")
        func progressive() async throws {
            let file = try served("video.mp4")
            let info = PlaybackFixtures.streamlessInfo(videoId, from: "Android")
            let vm = await player([])
            let stream = await ProgressiveRoute(
                attempt: StreamAttempt(.androidVR, .firstChoice), info: info, file: file
            )
            .prepare(for: vm.session, in: vm.routeContext)
            vm.player.replaceCurrentItem(with: stream.item)
            await settled(stream.item)

            #expect(stream.item.status == .readyToPlay)
            stream.helper?.stop()
        }

        @Test("The audio file of a video without sound-only HLS plays")
        func audioOnly() async throws {
            let audio = ScriptedMedia.audio(url: try served("audio.m4a"))
            let vm = await player([audio], hls: try ScriptedMedia.copy("video.mp4"))
            vm.isAudioOnlyMode = true
            vm.load(video: PlaybackFixtures.video(videoId))
            await waitUntil { !vm.isLoading && vm.route != nil && !vm.session.isStarting }
            await settled(try #require(vm.player.currentItem))

            #expect(vm.route?.audioOnly == true)
            #expect(vm.player.currentItem?.status == .readyToPlay)
            vm.close()
        }

        @Test(
            "The audio file's server stops when the video comes back, or the player closes", arguments: [true, false])
        func audioOnlyServerStops(videoComesBack: Bool) async throws {
            let audio = try served("audio.m4a")
            let vm = await player([ScriptedMedia.audio(url: audio)], hls: try ScriptedMedia.copy("video.mp4"))
            vm.isAudioOnlyMode = true
            vm.load(video: PlaybackFixtures.video(videoId))
            await waitUntil { !vm.isLoading && vm.route != nil && !vm.session.isStarting }
            let server = try #require(vm.session.audioOnlyStream?.server)
            try #require(server.address(of: audio) != audio)

            if videoComesBack { vm.toggleAudioOnlyLive() } else { vm.close() }

            #expect(server.address(of: audio) == audio)
            vm.close()
        }

        @Test("The indexes of AV1 files are asked for over IPv4")
        func av1Indexes() async throws {
            let formats = [
                ScriptedMedia.video(2160, codec: "video/mp4; codecs=\"av01.0.12M.08\"", url: try served("indexed.m4a")),
                ScriptedMedia.audio(url: try served("indexed.m4a")),
            ]
            let info = try ScriptedMedia.answer(videoId, formats: formats).get()
            let vm = await player(formats)
            let conditions = StreamPlan.Conditions(
                maximumHeight: nil, compositionHeight: 2160, allowsHDR: false, decodesAV1: true, minimumUHDHeight: 1081)
            let route = try #require(AV1Route(info, blocked: false, conditions: conditions))
            let stream = try await route.prepare(for: vm.session, in: vm.routeContext)

            #expect(!http.requests.isEmpty)
            #expect(http.requests.allSatisfy { $0.connections == .ipv4 })
            stream.helper?.stop()
        }

        @Test("The byte ranges of a playlist the app made come from the server")
        func madePlaylist() async throws {
            let file = try served("indexed.m4a")
            let index = try #require(DASHSegmentIndex.parse(try ScriptedMedia.data("indexed.m4a")))
            let server = IPv4StreamServer(headers: StreamHeaders(userAgent: "test"), http: http)
            try #require(await server.start())
            let loader = InMemoryPlaylistLoader(
                playlists: ["audio.m3u8": DASHToHLS.mediaPlaylist(url: file, index: index)], segmentServer: server)
            let item = AVPlayerItem(asset: try #require(loader.makeAsset(multivariantName: "audio.m3u8")))
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            await settled(item)

            #expect(item.status == .readyToPlay)
            #expect(http.requestsOverIPv4.allSatisfy { $0.url == file })
            loader.stop()
        }
    }
}
