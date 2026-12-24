import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// Which client's SABR stream plays, and what follows when it fails. load() writes the shared queue store's playing
// index.
extension CurrentQueueStoreSharedSuites {
    @Suite("SABR playback", .timeLimit(.minutes(1)))
    @MainActor
    struct SABRPlaybackTests {
        private let videoId = "sabr"
        private let http = SABRServer()

        nonisolated private static let (h264, av1) = (
            "video/mp4; codecs=\"avc1.640028\"", "video/mp4; codecs=\"av01.0.12M.08\""
        )
        nonisolated private static let av1HDR = "video/mp4; codecs=\"av01.0.13M.10.0.110.09.16.09.0\""
        nonisolated private static let (vp9, vp9HDR) = ("video/webm; codecs=\"vp9\"", "video/webm; codecs=\"vp9.2\"")
        private static let audio = SABRStream.format(140, "audio/mp4; codecs=\"mp4a.40.2\"")

        private static func audio(in language: String, isOriginal: Bool) -> SABRStream.Format {
            var description = audio.description
            description.audioLanguage = language
            description.isOriginalAudio = isOriginal
            return SABRStream.Format(id: audio.id, description: description)
        }

        private func answer(
            _ video: [SABRStream.Format], audio: [SABRStream.Format] = [Self.audio], from title: String = "SABR",
            at address: URL = SABRServer.address
        ) -> PlayerInfo {
            PlayerInfo(
                video: Video(id: videoId, title: title, channelTitle: ""),
                sabr: .scripted(video + audio, at: address), captionTracks: [], trackingURLs: nil, endCards: [])
        }

        /// A client's answer in H.264, at an address of its own.
        /// - Parameter languages: the audio's, the original first; none for a video with one track.
        private func answer(
            from client: PlayerClient, languages: [String] = []
        ) throws -> (address: URL, answer: Result<PlayerInfo, any Error>) {
            let address = try ScriptedMedia.remote("\(client)")
            let formats = [
                SABRStream.format(137, height: 1080, Self.h264), SABRStream.format(135, height: 480, Self.h264),
            ]
            let header = try ScriptedMedia.data("indexed.m4a").prefix(764)
            for format in formats + [Self.audio] { http.serve(header: header, of: format) }
            let audio = languages.enumerated().map { Self.audio(in: $1, isOriginal: $0 == 0) }
            return (
                address,
                .success(answer(formats, audio: audio.isEmpty ? [Self.audio] : audio, from: "\(client)", at: address))
            )
        }

        /// A player whose regular request gets no stream addresses, and whose other clients don't answer.
        private func player(
            items: [ScriptedItemStatuses.Outcome], decoding: [VideoCodec] = []
        ) async -> ScriptedPlayer {
            let player = ScriptedPlayer(items: items, decoding: decoding, http: http)
            await player.api.answer(.iOS, with: .failure(APIError.missingStreamURLs))
            return player
        }

        @Test("Without a SABR stream the clients of the other streams follow, and then the error shows")
        func noStreamAtAll() async {
            let player = await player(items: [])
            player.vm.load(video: PlaybackFixtures.video(videoId))
            await player.vm.session.loadTask?.value
            await player.vm.session.exhaustiveRetryTask?.value
            #expect(await player.api.sabrRequests == [.iOSGoogleApp, .visionOS, .iOSProducer])
            #expect(await player.playerRequests(for: videoId) == ["iOS \(videoId)"] + ScriptedPlayer.cascade(videoId))
            #expect(player.vm.error != nil)
        }

        @Test("A client that YouTube refuses doesn't keep the others from being asked")
        func asksOnAfterABlock() async throws {
            let player = await player(items: [.ready])
            await player.api.answerSABR(.iOSGoogleApp, with: .failure(APIError.ipBlocked("refused")))
            await player.api.answerSABR(.visionOS, with: try answer(from: .visionOS).answer)
            player.vm.load(video: PlaybackFixtures.video(videoId))
            _ = try await player.statuses.item(1)
            await waitUntil { !player.vm.isLoading }

            #expect(player.vm.route?.stream == .sabr(.visionOS))
            #expect(player.vm.error == nil)
            player.vm.close()
        }

        @Test("A client whose stream would stop after a minute makes way for the next before anything shows")
        func skipsAStreamThatWouldStop() async throws {
            let player = await player(items: [.ready])
            let (stopping, googleApp) = try answer(from: .iOSGoogleApp)
            http.stopAfterAMinute(stopping)
            await player.api.answerSABR(.iOSGoogleApp, with: googleApp)
            await player.api.answerSABR(.visionOS, with: try answer(from: .visionOS).answer)
            player.vm.load(video: PlaybackFixtures.video(videoId))
            _ = try await player.statuses.item(1)
            await waitUntil { !player.vm.isLoading }

            #expect(player.statuses.items.count == 1)
            #expect(player.vm.route?.stream == .sabr(.visionOS))
            #expect(player.vm.route?.capsQualityInPlace == true)
            #expect(player.vm.availableFormats.map(\.height) == [1080, 480])
            #expect(player.vm.trackServer != nil)
            #expect(player.vm.error == nil)
            #expect(await player.api.sabrRequests == [.iOSGoogleApp, .visionOS])
            player.vm.close()
        }

        @Test("A client whose stream stops midway comes after all others, also those of the other streams")
        func failsMidPlay() async throws {
            let player = await player(items: [.ready, .ready])
            let vm = player.vm
            await player.api.answerSABR(.iOSGoogleApp, with: try answer(from: .iOSGoogleApp).answer)
            vm.load(video: PlaybackFixtures.video(videoId))
            let failed = try await player.statuses.item(1)
            await waitUntil { !vm.isLoading }
            vm.playingItem = failed
            #expect(vm.route?.stream == .sabr(.iOSGoogleApp))

            vm.recoverFromPlaybackFailure(of: failed, error: nil, trigger: "failed to play to end")
            _ = try await player.statuses.item(2)
            await vm.session.exhaustiveRetryTask?.value

            #expect(await player.api.sabrRequests == [.iOSGoogleApp, .visionOS, .iOSProducer, .iOSGoogleApp])
            #expect(await player.playerRequests(for: videoId) == ScriptedPlayer.cascade(videoId))
            #expect(vm.route?.stream == .sabr(.iOSGoogleApp))
            vm.close()
        }

        @Test(
            "A client without the preferred language plays only when none of the others has it",
            arguments: [
                (["en-US", "de"], SABRSource.visionOS, [PlayerClient.iOSGoogleApp, .visionOS]),
                (["en-US"], .iOSGoogleApp, [.iOSGoogleApp, .visionOS, .iOSProducer]),
            ])
        func preferredLanguage(visionOS: [String], plays: SABRSource, asked: [PlayerClient]) async throws {
            let player = await player(items: [.ready])
            player.vm.settings.preferredAudioLanguage = "de"
            await player.api.answerSABR(
                .iOSGoogleApp, with: try answer(from: .iOSGoogleApp, languages: ["en-US"]).answer)
            await player.api.answerSABR(.visionOS, with: try answer(from: .visionOS, languages: visionOS).answer)
            player.vm.load(video: PlaybackFixtures.video(videoId))
            _ = try await player.statuses.item(1)
            await waitUntil { !player.vm.isLoading }

            #expect(player.vm.route?.stream == .sabr(plays))
            #expect(await player.api.sabrRequests == asked)
            player.vm.close()
        }

        @Test("A client without the preferred language still gets its turn when nothing comes from the others")
        func otherLanguageAfterSilence() async throws {
            let player = await player(items: [.neverReady, .neverReady, .ready])
            player.vm.settings.preferredAudioLanguage = "de"
            await player.api.answerSABR(
                .iOSGoogleApp, with: try answer(from: .iOSGoogleApp, languages: ["en-US"]).answer)
            for client in [PlayerClient.visionOS, .iOSProducer] {
                await player.api.answerSABR(client, with: try answer(from: client, languages: ["en-US", "de"]).answer)
            }
            player.vm.load(video: PlaybackFixtures.video(videoId))
            _ = try await player.statuses.item(3)
            await waitUntil { !player.vm.isLoading }

            #expect(player.vm.route?.stream == .sabr(.iOSGoogleApp))
            #expect(player.vm.error == nil)
            player.vm.close()
        }

        @Test("A stream that failed in the preferred language is replaced by one in another")
        func otherLanguageAfterAFailure() async throws {
            let player = await player(items: [.ready, .ready])
            let vm = player.vm
            vm.settings.preferredAudioLanguage = "de"
            await player.api.answerSABR(
                .iOSGoogleApp, with: try answer(from: .iOSGoogleApp, languages: ["en-US"]).answer)
            await player.api.answerSABR(
                .visionOS, with: try answer(from: .visionOS, languages: ["en-US", "de"]).answer)
            vm.load(video: PlaybackFixtures.video(videoId))
            let failed = try await player.statuses.item(1)
            await waitUntil { !vm.isLoading }
            vm.playingItem = failed
            #expect(vm.route?.stream == .sabr(.visionOS))

            vm.recoverFromPlaybackFailure(of: failed, error: nil, trigger: "failed to play to end")
            _ = try await player.statuses.item(2)
            await vm.session.exhaustiveRetryTask?.value

            #expect(vm.route?.stream == .sabr(.iOSGoogleApp))
            vm.close()
        }

        /// A client's answer with 1080p in H.264 and 2160p in `codec`.
        private func uhdAnswer(from client: PlayerClient, in codec: String) throws -> Result<PlayerInfo, any Error> {
            let isWebM = codec.hasPrefix("video/webm")
            let file = try ScriptedMedia.data(isWebM ? "video.webm" : "indexed.m4a")
            let uhd = SABRStream.format(
                isWebM ? 313 : 401, height: 2160, codec, length: isWebM ? Int64(file.count) : nil)
            http.serve(header: isWebM ? file : file.prefix(764), of: uhd)
            let (address, info) = try answer(from: client)
            let formats = [uhd] + (try #require(try info.get().sabr).formats)
            return .success(answer(formats, audio: [], from: "\(client)", at: address))
        }

        @Test("A client whose 4K this Apple TV can't show makes way for one whose 4K it can", arguments: [av1, vp9HDR])
        func otherCodec(codec: String) async throws {
            let player = await player(items: [.ready], decoding: [.vp9])
            await player.api.answerSABR(.iOSGoogleApp, with: try uhdAnswer(from: .iOSGoogleApp, in: codec))
            await player.api.answerSABR(.visionOS, with: try uhdAnswer(from: .visionOS, in: Self.vp9))
            player.vm.load(video: PlaybackFixtures.video(videoId))
            _ = try await player.statuses.item(1)
            await waitUntil { !player.vm.isLoading }

            #expect(player.vm.route?.stream == .sabr(.visionOS))
            #expect(player.vm.availableFormats.map(\.height) == [2160])
            #expect(player.vm.availableFormats.map(\.mimeType) == [Self.vp9])
            #expect(await player.api.sabrRequests == [.iOSGoogleApp, .visionOS])
            #expect(await player.playerRequests(for: videoId).isEmpty)
            player.vm.close()
        }

        @Test("With 4K that nobody has in a codec this Apple TV decodes, the first client's 1080p plays")
        func noOtherCodec() async throws {
            let player = await player(items: [.ready], decoding: [.vp9])
            await player.api.answerSABR(.iOSGoogleApp, with: try uhdAnswer(from: .iOSGoogleApp, in: Self.av1))
            player.vm.load(video: PlaybackFixtures.video(videoId))
            _ = try await player.statuses.item(1)
            await waitUntil { !player.vm.isLoading }

            #expect(player.vm.route?.stream == .sabr(.iOSGoogleApp))
            #expect(player.vm.availableFormats.map(\.height) == [1080, 480])
            #expect(await player.api.sabrRequests == [.iOSGoogleApp, .visionOS, .iOSProducer])
            #expect(player.vm.error == nil)
            player.vm.close()
        }

        @Test(
            "No other client is asked for a codec when this Apple TV decodes AV1, or plays only H.264",
            arguments: [([VideoCodec.vp9, .av1], [2160]), ([], [1080, 480])])
        func firstCodecIsFine(decoding: [VideoCodec], heights: [Int]) async throws {
            let player = await player(items: [.ready], decoding: decoding)
            await player.api.answerSABR(.iOSGoogleApp, with: try uhdAnswer(from: .iOSGoogleApp, in: Self.av1))
            player.vm.load(video: PlaybackFixtures.video(videoId))
            _ = try await player.statuses.item(1)
            await waitUntil { !player.vm.isLoading }

            #expect(player.vm.availableFormats.map(\.height) == heights)
            #expect(await player.api.sabrRequests == [.iOSGoogleApp])
            player.vm.close()
        }

        @Test("A video with one audio track isn't asked for in another language")
        func oneAudioTrack() async throws {
            let player = await player(items: [.ready])
            player.vm.settings.preferredAudioLanguage = "de"
            await player.api.answerSABR(.iOSGoogleApp, with: try answer(from: .iOSGoogleApp).answer)
            player.vm.load(video: PlaybackFixtures.video(videoId))
            _ = try await player.statuses.item(1)
            await waitUntil { !player.vm.isLoading }

            #expect(await player.api.sabrRequests == [.iOSGoogleApp])
            player.vm.close()
        }

        @Test("Streams that never get ready don't keep the error waiting for every client")
        func neverReady() async throws {
            let player = await player(items: [.neverReady, .neverReady, .neverReady])
            player.vm.hasAuthToken = true
            player.vm.tvSignIn.formatsForTesting = { _ in nil }
            let tvSignIn = PlayerClient.tvSamsungSABR(
                version: TVSignIn.appVersion,
                signatureTimestamp: ScriptedMedia.playerScript.signatureTimestamp)
            for client in [PlayerClient.iOSGoogleApp, .visionOS, tvSignIn, .iOSProducer] {
                await player.api.answerSABR(client, with: try answer(from: client).answer)
            }
            player.vm.load(video: PlaybackFixtures.video(videoId))
            await player.vm.session.loadTask?.value
            await player.vm.session.exhaustiveRetryTask?.value

            #expect(await player.api.sabrRequests == [.iOSGoogleApp, .visionOS])
            #expect(await player.playerRequests(for: videoId) == ["iOS \(videoId)"] + ScriptedPlayer.cascade(videoId))
            #expect(player.vm.error != nil)
            player.vm.close()
        }

        @Test("A file whose header doesn't come is left out, and the others play")
        func silentHeader() async throws {
            let (address, info) = try answer(from: .iOSGoogleApp)
            let silent = SABRStream.format(137, height: 1080, Self.h264)
            http.timeOut(silent)
            let player = await player(items: [])
            let conditions = StreamPlan.Conditions(
                maximumHeight: nil, compositionHeight: 2160, allowsHDR: false, codecs: [], minimumUHDHeight: 0)
            let route = try #require(
                SABRRoute(try info.get(), from: .iOSGoogleApp, conditions: conditions))
            let context = RouteContext(
                api: player.api, settings: player.vm.settings,
                environment: PlaybackEnvironment(http: http), preloadCache: player.cache)
            let stream = try await route.prepare(for: player.vm.session, in: context)
            #expect(stream.formats.map(\.height) == [480])
            #expect(stream.url == address)
            stream.helper?.stop()
        }

        struct Choice: Sendable {
            let formats: [SABRStream.Format]
            var codecs: [VideoCodec] = [.av1, .vp9]
            var hdr = true
            var maximumHeight: Int?
            let expected: [String]
        }

        nonisolated private static let choices = [
            Choice(
                formats: [
                    .init(2160, vp9HDR), .init(2160, vp9), .init(2160, av1), .init(1080, av1), .init(1080, h264),
                ], expected: ["vp9.2 2160"]),
            Choice(
                formats: [.init(2160, vp9HDR), .init(2160, av1HDR), .init(1080, av1HDR)],
                expected: ["AV1 HDR 2160", "AV1 HDR 1080"]),
            Choice(
                formats: [.init(2160, vp9), .init(2160, av1), .init(1080, av1), .init(1080, h264)],
                expected: ["AV1 2160", "AV1 1080"]),
            Choice(
                formats: [.init(2160, vp9HDR), .init(2160, vp9), .init(1080, h264)], codecs: [.vp9],
                expected: ["vp9.2 2160"]),
            Choice(
                formats: [.init(2160, vp9HDR), .init(2160, vp9), .init(1080, h264)], codecs: [.vp9], hdr: false,
                expected: ["vp9 2160"]),
            Choice(
                formats: [.init(2160, av1), .init(1080, vp9), .init(1080, h264)],
                expected: ["AV1 2160"]),
            Choice(
                formats: [.init(2160, av1), .init(1080, vp9), .init(1080, h264)], codecs: [.vp9],
                expected: ["vp9 1080"]),
            Choice(formats: [.init(1080, h264), .init(480, av1)], expected: ["H.264 1080"]),
            Choice(formats: [.init(2160, vp9), .init(1080, h264)], codecs: [], expected: ["H.264 1080"]),
            Choice(
                formats: [.init(2160, vp9), .init(720, vp9), .init(1080, h264)], maximumHeight: 720,
                expected: ["vp9 720"]),
            Choice(formats: [.init(240, h264), .init(144, h264)], expected: ["H.264 240"]),
        ]

        @Test("Plays the best picture, of equal ones the first codec's", arguments: choices)
        func codecChoice(choice: Choice) throws {
            let conditions = StreamPlan.Conditions(
                maximumHeight: choice.maximumHeight, compositionHeight: 2160, allowsHDR: choice.hdr,
                codecs: choice.codecs, minimumUHDHeight: 0)
            let route = try #require(
                SABRRoute(answer(choice.formats), from: .iOSGoogleApp, conditions: conditions))
            let names = [
                Self.av1: "AV1", Self.vp9: "vp9", Self.vp9HDR: "vp9.2", Self.av1HDR: "AV1 HDR", Self.h264: "H.264",
            ]
            #expect(route.ladder.map { "\(names[$0.mimeType] ?? "") \($0.height)" } == choice.expected)
        }
    }
}

extension SABRStream.Format {
    /// - Parameter height: also names the file, with the codec.
    fileprivate init(_ height: Int, _ mimeType: String) {
        self = SABRStream.format(height, height: height, mimeType)
    }
}
