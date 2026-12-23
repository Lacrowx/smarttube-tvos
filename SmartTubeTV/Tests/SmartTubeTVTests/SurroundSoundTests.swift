import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// A video's surround sound from the TV sign-in's answer, beside its VP9 files. The items' outcomes
// are scripted, so VP9 plays here although the Simulator can't decode it.
// load() writes the shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("Surround sound", .timeLimit(.minutes(1)))
    @MainActor
    struct SurroundSoundTests {
        private let videoId = "surround"

        /// A signed-in player whose VisionOS answer has a VP9 HLS stream and whose TV sign-in answer
        /// has VP9 files with stereo sound, and surround sound if `surround`.
        private func player(
            channels: Int, surround: Bool = true, blocked: Bool = false, codec: AppSettings.TVVideoCodec = .vp9,
            items: Int = 2, passing: Set<Duration> = [PlaybackTuning.itemStatusTimeout]
        ) async throws -> ScriptedPlayer {
            let player = ScriptedPlayer(
                items: Array(repeating: .ready, count: items), decoding: [.vp9], passing: passing,
                audioChannels: channels)
            player.vm.settings.tvVideoCodec = codec
            let api = player.api
            let video = try ScriptedMedia.remote("vp9-2160.webm")
            let stereo = try ScriptedMedia.remote("aac.m4a")
            let surroundSound = try ScriptedMedia.remote("ec-3.m4a")
            player.http.answer(video, status: 206, with: try ScriptedMedia.data("video.webm"))
            for audio in [stereo, surroundSound] {
                player.http.answer(audio, status: 206, with: try ScriptedMedia.data("indexed.m4a"))
            }
            let regular = try ScriptedMedia.copy("video.mp4")
            if blocked {
                await api.answer(.iOS, for: videoId, with: .failure(APIError.ipBlocked("blocked")))
            } else {
                await api.answer(.iOS, for: videoId, with: ScriptedMedia.answer(videoId, hls: regular))
            }
            await api.answer(
                .visionOS, for: videoId,
                with: ScriptedMedia.answer(videoId, hls: try ScriptedMedia.remote("visionos.m3u8")))
            var formats = [
                ScriptedMedia.video(2160, codec: "video/webm; codecs=\"vp9\"", url: video),
                ScriptedMedia.audio(url: stereo),
            ]
            if surround { formats.append(ScriptedMedia.surroundAudio(url: surroundSound)) }
            await api.answer(.tvSignIn, for: videoId, with: ScriptedMedia.answer(videoId, formats: formats))
            player.vm.hasAuthToken = true
            player.vm.tvSignInFormatsForTesting = { id in
                try? await api.fetchPlayerInfo(videoId: id, client: .tvSamsung(signatureTimestamp: 0))
            }
            return player
        }

        private func play(_ player: ScriptedPlayer) async {
            player.vm.load(video: PlaybackFixtures.video(videoId))
            await player.vm.session.loadTask?.value
            await waitUntil { !player.vm.isLoading }
        }

        private func tvSignInRequests(of player: ScriptedPlayer) async -> Int {
            await player.playerRequests(for: videoId).filter { $0.hasPrefix("TVSignIn ") }.count
        }

        @Test("A surround output plays the TV sign-in's surround sound with its VP9 files, not as a network block")
        func surroundOutput() async throws {
            let player = try await player(channels: 6)
            await play(player)
            let vm = player.vm

            #expect(vm.route?.description == "TVSignIn/VP9 surround")
            #expect(vm.session.stream?.audio?.audioChannels == 6)
            #expect(vm.blockedNetworkRoute == nil)
            #expect(vm.error == nil)
            #expect(await tvSignInRequests(of: player) == 1)
            vm.close()
        }

        /// What leaves no surround sound to ask for.
        enum NoSurround: CaseIterable, Sendable { case stereoOutput, settingOff }

        @Test("Without surround sound to play, the TV sign-in isn't asked", arguments: NoSurround.allCases)
        func notAsked(_ reason: NoSurround) async throws {
            let player = try await player(channels: reason == .stereoOutput ? 2 : 6)
            player.vm.settings.surroundSound = reason != .settingOff
            await play(player)

            #expect(player.vm.route?.description.contains("surround") == false)
            #expect(await tvSignInRequests(of: player) == 0)
            player.vm.close()
        }

        @Test("H.264 streams with addresses have no surround sound beside them")
        func h264() async throws {
            let player = try await player(channels: 6, codec: .h264)
            await play(player)

            #expect(player.vm.route?.description == "primaryHLS")
            player.vm.close()
        }

        @Test("A video without surround sound plays the other streams, after one TV sign-in request")
        func videoWithoutSurround() async throws {
            let player = try await player(channels: 6, surround: false)
            await play(player)

            #expect(player.vm.route?.description == "VisionOS/HLS")
            #expect(await tvSignInRequests(of: player) == 1)
            player.vm.close()
        }

        @Test("After a network block the TV sign-in is asked once, and its files play with the surround sound")
        func blockedNetwork() async throws {
            let player = try await player(channels: 6, blocked: true)
            await play(player)
            let vm = player.vm

            #expect(vm.route?.description == "TVSignIn/VP9")
            #expect(vm.blockedNetworkRoute == .vp9(hdr: false))
            #expect(vm.session.stream?.audio?.audioChannels == 6)
            #expect(await tvSignInRequests(of: player) == 1)
            vm.close()
        }

        @Test("After a network block a video without surround sound plays the files of the one TV sign-in request")
        func blockedNetworkWithoutSurround() async throws {
            let player = try await player(channels: 6, surround: false, blocked: true)
            await play(player)

            #expect(player.vm.route?.description == "TVSignIn/VP9")
            #expect(await tvSignInRequests(of: player) == 1)
            player.vm.close()
        }

        /// The playing item fails as the CDN's refusals make it fail.
        private func failMidPlay(_ player: ScriptedPlayer) throws {
            let item = try #require(player.vm.player.currentItem)
            player.vm.playingItem = item
            player.vm.currentTime = 7
            NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
        }

        @Test("Surround sound that fails mid-play again after a reload gives way to the stereo streams")
        func failsMidPlayTwice() async throws {
            let player = try await player(channels: 6, items: 4)
            await play(player)
            let vm = player.vm
            let played = player.statuses.items.count

            try failMidPlay(player)
            _ = try await player.statuses.item(played + 1)
            await vm.session.exhaustiveRetryTask?.value
            #expect(vm.route?.description == "TVSignIn/VP9 surround")

            try failMidPlay(player)
            _ = try await player.statuses.item(played + 2)
            await vm.session.exhaustiveRetryTask?.value
            #expect(vm.route?.description == "VisionOS/HLS")
            vm.close()
        }

        @Test("The AV1 playlist plays the surround sound and names its channels")
        func av1Playlist() async throws {
            let player = ScriptedPlayer(items: [], decoding: [.av1], audioChannels: 6)
            let video = try ScriptedMedia.remote("av1-2160.mp4")
            let surroundSound = try ScriptedMedia.remote("ec-3.m4a")
            for file in [video, surroundSound] {
                player.http.answer(file, status: 206, with: try ScriptedMedia.data("indexed.m4a"))
            }
            let info = try ScriptedMedia.answer(
                videoId,
                formats: [
                    ScriptedMedia.video(2160, codec: "video/mp4; codecs=\"av01.0.12M.08\"", url: video),
                    ScriptedMedia.audio(url: try ScriptedMedia.remote("aac.m4a")),
                    ScriptedMedia.surroundAudio(url: surroundSound),
                ]
            ).get()
            let conditions = StreamPlan.Conditions(
                maximumHeight: nil, compositionHeight: 2160, allowsHDR: false, decodesAV1: true, minimumUHDHeight: 0,
                audioChannels: 6)
            let route = try #require(AV1Route(info, tvSignIn: .surroundSound, conditions: conditions))
            let stream = try await route.prepare(for: player.vm.session, in: player.vm.routeContext)
            let playlist = try #require((stream.helper as? InMemoryPlaylistLoader)?.multivariantPlaylist)

            #expect(playlist.contains("URI=\"audio.m3u8\",CHANNELS=\"6\""))
            #expect(playlist.contains("CODECS=\"av01.0.12M.08,ec-3\""))
            #expect(stream.audio?.url == surroundSound)
            stream.helper?.stop()
        }

        @Test("Surround sound that takes too long gives way to the stereo streams, which are ready")
        func answerTakesTooLong() async throws {
            let player = try await player(channels: 6, passing: [PlaybackTuning.surroundSoundDeadline])
            let gate = Gate()
            await gate.hold("TV sign-in")
            player.vm.tvSignInFormatsForTesting = { _ in
                await gate.pass("TV sign-in")
                return nil
            }
            await play(player)

            #expect(player.vm.route?.description == "VisionOS/HLS")
            await gate.release("TV sign-in")
            player.vm.close()
        }

        @Test("A dubbed video's files aren't prepared for its surround sound")
        func dubbedIsStereo() async throws {
            let player = try await player(channels: 6)
            var dub = ScriptedMedia.audio(url: try ScriptedMedia.remote("dub.m4a"))
            dub.isOriginalAudio = false
            let formats = [dub, ScriptedMedia.surroundAudio(url: try ScriptedMedia.remote("ec-3.m4a"))]
            await player.api.answer(.tvSignIn, for: videoId, with: ScriptedMedia.answer(videoId, formats: formats))

            let answer = await player.vm.fetchSurroundSoundWithTVSignIn(videoId: videoId)
            guard case .stereo = answer else {
                Issue.record("got \(answer)")
                return
            }
        }

        @Test(
            "The regular answer's 4K picture plays with the surround sound when the TV sign-in's stops below",
            arguments: [false, true])
        func pairedPicture(onlyOverIPv4: Bool) async throws {
            let player = try await player(channels: 6)
            let picture = try ScriptedMedia.remote("regular-2160.webm")
            player.http.answer(picture, status: 206, with: try ScriptedMedia.data("video.webm"))
            await player.api.onlyOverIPv4 { onlyOverIPv4 && $0 == picture }
            await player.api.answer(
                .visionOS, for: videoId,
                with: ScriptedMedia.answer(
                    videoId, formats: [ScriptedMedia.video(2160, codec: "video/webm; codecs=\"vp9\"", url: picture)],
                    hls: try ScriptedMedia.remote("visionos.m3u8")))
            await player.api.answer(
                .tvSignIn, for: videoId,
                with: ScriptedMedia.answer(
                    videoId,
                    formats: [
                        ScriptedMedia.video(
                            1440, codec: "video/webm; codecs=\"vp9\"", url: try ScriptedMedia.remote("vp9-2160.webm")),
                        ScriptedMedia.surroundAudio(url: try ScriptedMedia.remote("ec-3.m4a")),
                    ]))
            await play(player)

            let stream = try #require(player.vm.session.stream)
            #expect(stream.route.description == "TVSignIn/VP9 surround")
            #expect(stream.formats.map(\.url) == [picture])
            #expect(stream.audio?.audioChannels == 6)
            #expect(stream.loadsOverIPv4 == onlyOverIPv4)
            let connections = player.http.requests.filter { $0.url == picture }.map(\.connections)
            #expect(!connections.isEmpty && connections.allSatisfy { $0 == (onlyOverIPv4 ? .ipv4 : .shared) })
            #expect(player.vm.watchesConnectionSpeed)
            player.vm.close()
        }
    }
}
