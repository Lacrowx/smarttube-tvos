import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// What each Apple TV that runs tvOS 27 plays of a 4K video. A change that only looks right on the newest one fails
// here. load() writes the shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("4K on every Apple TV model", .timeLimit(.minutes(1)))
    @MainActor
    struct AppleTVModelTests {
        private let videoId = "4k"
        private let http = SABRServer()

        enum Model: CaseIterable {
            case secondGeneration, thirdGeneration, fourthGeneration

            /// What it decodes in hardware besides H.264.
            var decodes: [AppSettings.TVVideoCodec] {
                switch self {
                case .secondGeneration, .thirdGeneration: [.vp9]
                case .fourthGeneration: [.vp9, .av1]
                }
            }
        }

        enum File: String {
            case h264 = "video/mp4; codecs=\"avc1.640028\""
            case vp9 = "video/webm; codecs=\"vp9\""
            case vp9HDR = "video/webm; codecs=\"vp9.2\""
            case av1 = "video/mp4; codecs=\"av01.0.12M.08\""
            case av1HDR = "video/mp4; codecs=\"av01.0.13M.10.0.110.09.16.09.0\""

            var itag: Int {
                switch self {
                case .h264: 137
                case .vp9: 313
                case .vp9HDR: 337
                case .av1: 401
                case .av1HDR: 701
                }
            }
        }

        enum Clip {
            case sdr, hdr

            /// The 2160p files of the clients, as YouTube listed them on 2026-12-24.
            var firstClient: [File] { self == .sdr ? [.av1] : [.vp9HDR, .av1HDR] }
            var otherClients: [File] { self == .sdr ? [.vp9, .av1] : [.vp9, .vp9HDR, .av1HDR] }
        }

        struct Example: Sendable {
            let clip: Clip
            let tvShowsHDR: Bool
            let setting: AppSettings.TVVideoCodec
            /// On the 2nd and 3rd generation, and on the 4th.
            let withoutAV1: File
            let withAV1: File

            func plays(on model: Model) -> File { model == .fourthGeneration ? withAV1 : withoutAV1 }
        }

        nonisolated private static let examples = [
            Example(clip: .sdr, tvShowsHDR: true, setting: .auto, withoutAV1: .vp9, withAV1: .av1),
            Example(clip: .sdr, tvShowsHDR: false, setting: .auto, withoutAV1: .vp9, withAV1: .av1),
            Example(clip: .hdr, tvShowsHDR: true, setting: .auto, withoutAV1: .vp9HDR, withAV1: .vp9HDR),
            Example(clip: .hdr, tvShowsHDR: false, setting: .auto, withoutAV1: .vp9, withAV1: .vp9),
            Example(clip: .sdr, tvShowsHDR: true, setting: .vp9, withoutAV1: .vp9, withAV1: .vp9),
            Example(clip: .sdr, tvShowsHDR: false, setting: .vp9, withoutAV1: .vp9, withAV1: .vp9),
            Example(clip: .hdr, tvShowsHDR: true, setting: .vp9, withoutAV1: .vp9HDR, withAV1: .vp9HDR),
            Example(clip: .hdr, tvShowsHDR: false, setting: .vp9, withoutAV1: .vp9, withAV1: .vp9),
            Example(clip: .sdr, tvShowsHDR: true, setting: .av1, withoutAV1: .vp9, withAV1: .av1),
            Example(clip: .sdr, tvShowsHDR: false, setting: .av1, withoutAV1: .vp9, withAV1: .av1),
            Example(clip: .hdr, tvShowsHDR: true, setting: .av1, withoutAV1: .vp9HDR, withAV1: .av1HDR),
            Example(clip: .hdr, tvShowsHDR: false, setting: .av1, withoutAV1: .vp9, withAV1: .vp9),
        ]

        /// An answer with 1080p in H.264 and 2160p in `files`.
        private func answer(_ files: [File], hls: URL? = nil) throws -> Result<PlayerInfo, any Error> {
            let (webM, mp4) = (try ScriptedMedia.data("video.webm"), try ScriptedMedia.data("indexed.m4a").prefix(764))
            let video = ([.h264] + files).map { file in
                let isWebM = file.rawValue.hasPrefix("video/webm")
                let format = SABRStream.format(
                    file.itag, height: file == .h264 ? 1080 : 2160, file.rawValue,
                    length: isWebM ? Int64(webM.count) : nil)
                http.serve(header: isWebM ? webM : mp4, of: format)
                return format
            }
            let audio = SABRStream.format(140, "audio/mp4; codecs=\"mp4a.40.2\"")
            http.serve(header: mp4, of: audio)
            return .success(
                PlayerInfo(
                    video: Video(id: videoId, title: "", channelTitle: ""), sabr: .scripted(video + [audio]),
                    hlsURL: hls, captionTracks: [], trackingURLs: nil, endCards: []))
        }

        private func player(
            _ model: Model, tvShowsHDR: Bool = true, displayHeight: Int = 2160,
            setting: AppSettings.TVVideoCodec = .auto
        ) async -> ScriptedPlayer {
            let player = ScriptedPlayer(
                items: [.ready], decoding: model.decodes, allowsHDR: tvShowsHDR, displayHeight: displayHeight,
                http: http)
            player.vm.settings.tvVideoCodec = setting
            await player.api.answer(.iOS, with: .failure(APIError.missingStreamURLs))
            return player
        }

        private func play(_ player: ScriptedPlayer) async throws {
            player.vm.load(video: PlaybackFixtures.video(videoId))
            _ = try await player.statuses.item(1)
            await waitUntil { !player.vm.isLoading }
        }

        private func expect(_ player: ScriptedPlayer, plays file: File) {
            let best = player.vm.availableFormats.first
            #expect(best?.height == 2160)
            #expect(best?.mimeType == file.rawValue)
        }

        @Test("A 4K video plays in 4K, in a codec the model decodes", arguments: Model.allCases, examples)
        func everyClientAnswers(model: Model, example: Example) async throws {
            let player = await player(model, tvShowsHDR: example.tvShowsHDR, setting: example.setting)
            await player.api.answerSABR(.iOSGoogleApp, with: try answer(example.clip.firstClient))
            await player.api.answerSABR(.visionOS, with: try answer(example.clip.otherClients))
            try await play(player)
            expect(player, plays: example.plays(on: model))
            player.vm.close()
        }

        @Test(
            "No more is loaded than the TV shows or the settings allow, and no other client asked for it",
            arguments: Model.allCases,
            [(1080, AppSettings.VideoQuality.auto), (2160, .q1080), (1080, .q1080)])
        func upToFullHD(model: Model, limit: (display: Int, quality: AppSettings.VideoQuality)) async throws {
            let player = await player(model, displayHeight: limit.display)
            player.vm.settings.preferredQuality = limit.quality
            await player.api.answerSABR(.iOSGoogleApp, with: try answer(Clip.sdr.firstClient))
            await player.api.answerSABR(.visionOS, with: try answer(Clip.sdr.otherClients))
            try await play(player)
            #expect(player.vm.availableFormats.map(\.height) == [1080])
            #expect(await player.api.sabrRequests == [.iOSGoogleApp])
            player.vm.close()
        }

        @Test("4K picked in Settings plays on a 1080p TV too", arguments: Model.allCases)
        func pickedUHD(model: Model) async throws {
            let player = await player(model, displayHeight: 1080)
            player.vm.settings.preferredQuality = .q2160
            await player.api.answerSABR(.iOSGoogleApp, with: try answer(Clip.sdr.firstClient))
            await player.api.answerSABR(.visionOS, with: try answer(Clip.sdr.otherClients))
            try await play(player)
            expect(player, plays: model == .fourthGeneration ? .av1 : .vp9)
            player.vm.close()
        }

        @Test("The second client is prepared for only where some video needs it", arguments: Model.allCases)
        func secondClient(model: Model) {
            func isNeeded(
                hdr: Bool = true, height: Int = 2160, _ codec: AppSettings.TVVideoCodec = .auto,
                _ quality: AppSettings.VideoQuality = .auto
            ) -> Bool {
                let vm = ScriptedPlayer(
                    items: [], decoding: model.decodes, allowsHDR: hdr, displayHeight: height, http: http
                ).vm
                defer { vm.close() }
                vm.settings.tvVideoCodec = codec
                vm.settings.preferredQuality = quality
                return vm.environment.needsSecondClient(for: vm.settings)
            }
            #expect(isNeeded() == (model != .fourthGeneration))
            #expect(isNeeded(hdr: false))
            #expect(isNeeded(.vp9))
            #expect(!isNeeded(hdr: false, .h264))
            #expect(!isNeeded(hdr: false, height: 1080))
            #expect(!isNeeded(hdr: false, .auto, .q1080))
        }

        @Test("Also on a network where only the sign-in is answered", arguments: Model.allCases, [Clip.sdr, .hdr])
        func onlyTheSignInIsAnswered(model: Model, clip: Clip) async throws {
            let player = await player(model)
            player.vm.hasAuthToken = true
            player.vm.tvSignIn.formatsForTesting = { _ in nil }
            for client in [PlayerClient.iOSGoogleApp, .visionOS] {
                await player.api.answerSABR(client, with: .failure(APIError.ipBlocked("blocked")))
            }
            let signedIn = PlayerClient.tvSamsungSABR(
                version: TVSignIn.appVersion, signatureTimestamp: ScriptedMedia.playerScript.signatureTimestamp)
            await player.api.answerSABR(signedIn, with: try answer(clip.otherClients))
            try await play(player)
            expect(player, plays: clip == .sdr ? .vp9 : .vp9HDR)
            player.vm.close()
        }

        @Test("Without a SABR stream that starts, the HLS stream with VP9 is the backup", arguments: Model.allCases)
        func backup(model: Model) async throws {
            let player = await player(model)
            await player.api.answerSABR(.iOSGoogleApp, with: try answer([.av1]))
            await player.api.answerSABR(
                .visionOS, with: try answer([.vp9, .av1], hls: try ScriptedMedia.remote("master.m3u8")))
            http.stopAfterAMinute(SABRServer.address)
            try await play(player)
            #expect(player.vm.route?.description == "VisionOS/HLS")
            #expect(player.vm.session.stream?.hls?.policy.keepsVP9 == true)
            player.vm.close()
        }
    }
}
