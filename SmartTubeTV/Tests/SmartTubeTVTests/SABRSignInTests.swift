import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// SABR streams with the TV sign-in, the only ones left on a blocked network. load() writes the shared queue store's
// playing index, and the TV app's version is the whole app's.
extension CurrentQueueStoreSharedSuites {
    @Suite("SABR with the TV sign-in", .timeLimit(.minutes(1)))
    @MainActor
    struct SABRSignInTests {
        private let videoId = "sabr-sign-in"
        private let http = SABRServer()
        private let blocked = Result<PlayerInfo, any Error>.failure(APIError.ipBlocked("blocked"))

        nonisolated private static let h264 = "video/mp4; codecs=\"avc1.640028\""
        private static let stereo = SABRStream.format(140, "audio/mp4; codecs=\"mp4a.40.2\"")
        private static let surround = SABRStream.Format(
            id: SABRStream.FormatID(itag: 328, lastModified: 1, tags: nil),
            description: VideoFormat(
                label: "", width: 0, height: 0, fps: 30, mimeType: "audio/mp4; codecs=\"ec-3\"", audioChannels: 6))

        private static func client(version: String = InnerTubeClients.TV.version) -> PlayerClient {
            .tvSamsungSABR(version: version, signatureTimestamp: ScriptedMedia.playerScript.signatureTimestamp)
        }

        private func answer(
            height: Int = 1080, surround: Bool = false, at address: String = "tv"
        ) throws -> Result<PlayerInfo, any Error> {
            let formats =
                [SABRStream.format(137, height: height, Self.h264), Self.stereo] + (surround ? [Self.surround] : [])
            let start = try ScriptedMedia.data("indexed.m4a").prefix(764)
            for format in formats { http.serve(header: start, of: format) }
            return .success(
                PlayerInfo(
                    video: Video(id: videoId, title: "TV", channelTitle: ""),
                    sabr: .scripted(formats, at: try ScriptedMedia.remote(address)), captionTracks: [],
                    trackingURLs: nil, endCards: []))
        }

        /// A signed-in player whose sign-in gets no files with addresses.
        private func player(
            items: [ScriptedItemStatuses.Outcome] = [.ready], channels: Int = 2, isBlocked: Bool = true
        ) async -> ScriptedPlayer {
            PlaybackViewModel.tvAppVersion = InnerTubeClients.TV.version
            let player = ScriptedPlayer(items: items, audioChannels: channels, http: http)
            player.vm.hasAuthToken = true
            player.vm.tvSignInFormatsForTesting = { _ in nil }
            await player.api.answer(.iOS, with: isBlocked ? blocked : .failure(APIError.missingStreamURLs))
            if isBlocked { await player.api.answerSABR(.iOSGoogleApp, with: blocked) }
            return player
        }

        private func play(_ player: ScriptedPlayer) async {
            player.vm.load(video: PlaybackFixtures.video(videoId))
            await player.vm.session.loadTask?.value
            await waitUntil { !player.vm.isLoading }
        }

        @Test("On a blocked network the sign-in's stream plays, and no other client is asked for one")
        func blockedNetwork() async throws {
            let player = await player(items: [.ready, .ready])
            await player.api.answerSABR(Self.client(), with: try answer())
            await play(player)
            #expect(player.vm.route?.stream == .sabr(.tvSignIn))
            #expect(player.vm.error == nil)
            #expect(player.vm.signInReason == nil)
            #expect(await player.api.sabrRequests == [.iOSGoogleApp, Self.client()])
            await play(player)
            #expect(await player.api.sabrRequests == [.iOSGoogleApp, Self.client(), Self.client()])
            #expect(await player.playerRequests(for: videoId).isEmpty)
            player.vm.close()
        }

        @Test("A block found out by another client leads there too")
        func anotherClientBlocked() async throws {
            let player = await player(isBlocked: false)
            await player.api.answerSABR(.visionOS, with: blocked)
            await player.api.answerSABR(Self.client(), with: try answer())
            await play(player)
            #expect(player.vm.route?.stream == .sabr(.tvSignIn))
            #expect(await player.api.sabrRequests == [.iOSGoogleApp, .visionOS, Self.client()])
            player.vm.close()
        }

        @Test("Signed out, a block shows its error after one more client, which later videos ask alone")
        func signedOut() async throws {
            let player = await player()
            player.vm.hasAuthToken = false
            await player.api.answerSABR(Self.client(), with: try answer())
            await play(player)
            #expect(player.vm.signInReason == .toPlay)
            #expect(await player.api.sabrRequests == [.iOSGoogleApp, .visionOS])
            player.vm.load(video: PlaybackFixtures.video("later"))
            await player.vm.session.loadTask?.value
            #expect(await player.api.sabrRequests == [.iOSGoogleApp, .visionOS, .visionOS])
            player.vm.close()
        }

        @Test("With only the 4K request blocked, the sign-in's stream brings the 4K picture back")
        func pictureBlocked() async throws {
            let player = ScriptedPlayer(items: [.ready], decoding: [.vp9], http: http)
            player.vm.hasAuthToken = true
            player.vm.tvSignInFormatsForTesting = { _ in nil }
            await player.api.answer(
                .iOS,
                with: ScriptedMedia.answer(
                    videoId, formats: [ScriptedMedia.h264(2160, url: try ScriptedMedia.remote("file.mp4"))],
                    hls: try ScriptedMedia.copy("video.mp4")))
            await player.api.answer(.visionOS, with: blocked)
            await player.api.answerSABR(Self.client(), with: try answer(height: 2160))
            await play(player)
            #expect(player.vm.route?.stream == .sabr(.tvSignIn))
            #expect(player.vm.availableFormats.map(\.height) == [2160])
            player.vm.close()
        }

        @Test(
            "Its own surround sound plays, and stereo when the stream with it doesn't start", arguments: [true, false])
        func surroundSound(starts: Bool) async throws {
            let player = await player(items: starts ? [.ready] : [.failed, .ready], channels: 6)
            await player.cache.pauseForNetworkBlock()
            await player.api.answerSABR(Self.client(), with: try answer(surround: true))
            await play(player)
            #expect(player.vm.route?.stream == .sabr(.tvSignIn, surroundSound: starts ? .tvSignIn : nil))
            #expect(player.vm.session.stream?.audio?.audioChannels == (starts ? 6 : nil))
            #expect(await player.api.sabrRequests == [Self.client()])
            player.vm.close()
        }

        @Test("A stream that fails on a blocked network is asked for again with the sign-in only")
        func failsMidPlay() async throws {
            let player = await player(items: [.ready, .ready])
            await player.api.answerSABR(Self.client(), with: try answer())
            await play(player)
            let failed = try await player.statuses.item(1)
            player.vm.playingItem = failed
            player.vm.recoverFromPlaybackFailure(of: failed, error: nil, trigger: "failed to play to end")
            _ = try await player.statuses.item(2)
            await player.vm.session.exhaustiveRetryTask?.value
            #expect(player.vm.route?.stream == .sabr(.tvSignIn))
            #expect(await player.api.sabrRequests == [.iOSGoogleApp, Self.client(), Self.client()])
            player.vm.close()
        }

        /// How YouTube stops serving an old version of its TV app.
        enum Retired: CaseIterable, Sendable { case noAnswer, stopsAfterAMinute }

        @Test(
            "A TV app version YouTube no longer serves makes way for the current one, also for later videos",
            arguments: Retired.allCases)
        func retiredVersion(_ retired: Retired) async throws {
            let player = await player(items: [.ready, .ready])
            defer { PlaybackViewModel.tvAppVersion = InnerTubeClients.TV.version }
            await player.api.serveTVApp("8.1")
            if retired == .stopsAfterAMinute {
                http.stopAfterAMinute(try ScriptedMedia.remote("old"))
                await player.api.answerSABR(Self.client(), with: try answer(at: "old"))
            }
            await player.api.answerSABR(Self.client(version: "8.1"), with: try answer())
            await play(player)
            #expect(player.vm.route?.stream == .sabr(.tvSignIn))
            await play(player)
            #expect(player.vm.route?.stream == .sabr(.tvSignIn))
            #expect(
                await player.api.sabrRequests
                    == [.iOSGoogleApp, Self.client(), Self.client(version: "8.1"), Self.client(version: "8.1")])
            #expect(await player.api.tvAppVersionRequests == 1)
            player.vm.close()
        }

        @Test("When the current version gets no stream either, the known one is kept and the block's error shows")
        func noVersionHelps() async {
            let player = await player(items: [])
            await player.api.serveTVApp("8.1")
            await play(player)
            #expect(player.vm.error != nil)
            #expect(PlaybackViewModel.tvAppVersion == InnerTubeClients.TV.version)
            player.vm.close()
        }

        @Test("A sign-in YouTube refuses isn't tried as another version; the player asks for a new one")
        func refusedSignIn() async {
            let player = await player(items: [])
            await player.api.serveTVApp("8.1")
            await player.api.answerSABR(Self.client(), with: blocked)
            await play(player)
            #expect(player.vm.signInReason == .toPlay)
            #expect(await player.api.tvAppVersionRequests == 0)
            player.vm.close()
        }
    }
}
