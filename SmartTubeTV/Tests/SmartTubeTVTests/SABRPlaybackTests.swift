import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// SABR streams play only when nothing else does. load() writes the shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("SABR playback", .timeLimit(.minutes(1)))
    @MainActor
    struct SABRPlaybackTests {
        private let videoId = "sabr"
        private let http = SABRServer()

        nonisolated private static let (h264, av1) = (
            "video/mp4; codecs=\"avc1.640028\"", "video/mp4; codecs=\"av01.0.12M.08\""
        )
        nonisolated private static let (vp9, vp9HDR) = ("video/webm; codecs=\"vp9\"", "video/webm; codecs=\"vp9.2\"")
        private static let audio = SABRStream.format(140, "audio/mp4; codecs=\"mp4a.40.2\"")

        private func answer(
            _ video: [SABRStream.Format], from title: String = "SABR", at address: URL = SABRServer.address
        ) -> PlayerInfo {
            PlayerInfo(
                video: Video(id: videoId, title: title, channelTitle: ""),
                sabr: .scripted(video + [Self.audio], at: address), captionTracks: [], trackingURLs: nil, endCards: [])
        }

        /// A client's answer in H.264, at an address of its own.
        private func answer(from client: PlayerClient) throws -> (address: URL, answer: Result<PlayerInfo, any Error>) {
            let address = try ScriptedMedia.remote("\(client)")
            let formats = [
                SABRStream.format(137, height: 1080, Self.h264), SABRStream.format(135, height: 480, Self.h264),
            ]
            let header = try ScriptedMedia.data("indexed.m4a").prefix(764)
            for format in formats + [Self.audio] { http.serve(header: header, of: format) }
            return (address, .success(answer(formats, from: "\(client)", at: address)))
        }

        /// A player whose regular request gets no stream addresses, and whose other clients don't answer.
        private func player(items: [ScriptedItemStatuses.Outcome]) async -> ScriptedPlayer {
            let player = ScriptedPlayer(items: items, http: http)
            await player.api.answer(.iOS, with: .failure(APIError.missingStreamURLs))
            return player
        }

        @Test("When nothing else plays, the clients are asked for a SABR stream in turn, and then the error shows")
        func comesLast() async {
            let player = await player(items: [])
            player.vm.load(video: PlaybackFixtures.video(videoId))
            await player.vm.session.loadTask?.value
            await player.vm.session.exhaustiveRetryTask?.value
            #expect(await player.api.sabrRequests == [.iOSGoogleApp, .visionOS, .iOSProducer])
            #expect(await player.playerRequests(for: videoId).last == "Android \(videoId)")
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

        @Test("A stream that stops midway is replaced by the next client's at once, and by its own only after those")
        func failsMidPlay() async throws {
            let player = await player(items: [.ready, .ready])
            let vm = player.vm
            await player.api.answerSABR(.iOSGoogleApp, with: try answer(from: .iOSGoogleApp).answer)
            vm.load(video: PlaybackFixtures.video(videoId))
            let failed = try await player.statuses.item(1)
            await waitUntil { !vm.isLoading }
            vm.playingItem = failed
            #expect(vm.route?.stream == .sabr(.iOSGoogleApp))
            let asked = await player.playerRequests(for: videoId)

            vm.recoverFromPlaybackFailure(of: failed, error: nil, trigger: "failed to play to end")
            _ = try await player.statuses.item(2)
            await vm.session.exhaustiveRetryTask?.value

            #expect(await player.api.sabrRequests == [.iOSGoogleApp, .visionOS, .iOSProducer, .iOSGoogleApp])
            #expect(await player.playerRequests(for: videoId) == asked)
            #expect(vm.route?.stream == .sabr(.iOSGoogleApp))
            vm.close()
        }

        struct Choice: Sendable {
            let formats: [SABRStream.Format]
            var codecs: [AppSettings.TVVideoCodec] = [.av1, .vp9]
            var hdr = true
            var decodesAV1 = true
            var maximumHeight: Int?
            let expected: [String]
        }

        nonisolated private static let choices = [
            Choice(
                formats: [
                    .init(2160, vp9HDR), .init(2160, vp9), .init(2160, av1), .init(1080, av1), .init(1080, h264),
                ], expected: ["AV1 2160", "AV1 1080"]),
            Choice(
                formats: [.init(2160, vp9HDR), .init(2160, vp9), .init(1080, h264)], codecs: [.vp9],
                expected: ["vp9.2 2160"]),
            Choice(
                formats: [.init(2160, vp9HDR), .init(2160, vp9), .init(1080, h264)], codecs: [.vp9], hdr: false,
                expected: ["vp9 2160"]),
            Choice(
                formats: [.init(2160, av1), .init(1080, vp9), .init(1080, h264)], codecs: [.vp9],
                expected: ["AV1 2160"]),
            Choice(
                formats: [.init(2160, av1), .init(1080, vp9), .init(1080, h264)], codecs: [.vp9], decodesAV1: false,
                expected: ["vp9 1080"]),
            Choice(formats: [.init(1080, h264), .init(480, av1)], expected: ["H.264 1080"]),
            Choice(formats: [.init(2160, vp9), .init(1080, h264)], codecs: [], expected: ["H.264 1080"]),
            Choice(
                formats: [.init(2160, vp9), .init(720, vp9), .init(1080, h264)], maximumHeight: 720,
                expected: ["vp9 720"]),
            Choice(formats: [.init(240, h264), .init(144, h264)], expected: ["H.264 240"]),
        ]

        @Test("Plays the codec that reaches highest, and of several the preferred one", arguments: choices)
        func codecChoice(choice: Choice) throws {
            let conditions = StreamPlan.Conditions(
                maximumHeight: choice.maximumHeight, compositionHeight: 2160, allowsHDR: choice.hdr,
                decodesAV1: choice.decodesAV1,
                minimumUHDHeight: 0)
            let route = try #require(
                SABRRoute(
                    answer(choice.formats), from: .iOSGoogleApp, codecs: choice.codecs, conditions: conditions))
            let names = [Self.av1: "AV1", Self.vp9: "vp9", Self.vp9HDR: "vp9.2", Self.h264: "H.264"]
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
