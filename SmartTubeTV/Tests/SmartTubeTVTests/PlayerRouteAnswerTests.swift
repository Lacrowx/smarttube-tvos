import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// Several streams can be tried before one plays: whose answer and quality menu the load ends up with.
extension CurrentQueueStoreSharedSuites {
    @Suite("The answer and the menu belong to the stream that plays", .timeLimit(.minutes(1)))
    @MainActor
    struct PlayerRouteAnswerTests {
        private let videoId = "answer"

        /// A player whose own HLS stream has 1080p only, although its answer also names 720p, and
        /// whose AV1 stream has 2160p.
        private func start(items: [ScriptedItemStatuses.Outcome]) async throws -> ScriptedPlayer {
            let player = ScriptedPlayer(items: items, decoding: [.av1], passing: [])
            try await PlayerRoute.av1.prepare(player, videoId: videoId)
            let playlist = try ScriptedMedia.remote("own.m3u8")
            player.http.answer(
                playlist, status: 200,
                with: Data(
                    """
                    #EXTM3U
                    #EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080,CODECS="avc1.64002A,mp4a.40.2"
                    https://example.invalid/1080.m3u8
                    """.utf8))
            await player.api.answer(
                .iOS, for: videoId,
                with: ScriptedMedia.answer(
                    videoId,
                    formats: [1080, 720].map {
                        ScriptedMedia.h264($0, url: URL(filePath: "/dev/null"))
                    }, hls: playlist))
            await player.http.gate.hold(playlist.absoluteString)
            player.vm.load(video: PlaybackFixtures.video(videoId))
            return player
        }

        private func releasePlaylist(_ player: ScriptedPlayer) async throws {
            await player.http.gate.release(try ScriptedMedia.remote("own.m3u8").absoluteString)
        }

        @Test("The heights of the load's own stream don't replace the menu of the one in the player")
        func menuOfTheStreamInThePlayer() async throws {
            let player = try await start(items: [.neverReady])
            let vm = player.vm
            let item = try await player.statuses.item(1)
            let menu = vm.session.work[.menu]

            try await releasePlaylist(player)
            await menu?.value
            player.statuses.report(.readyToPlay, for: item)
            await vm.session.loadTask?.value

            #expect(vm.route?.description == "VisionOS/AV1")
            #expect(vm.availableFormats.map(\.height) == [2160])
            #expect(vm.hlsVariantURLs.isEmpty)
            vm.close()
        }

        @Test("A failed stream leaves neither its answer nor its menu to the next one")
        func failedStreamGivesBack() async throws {
            let player = try await start(items: [.neverReady, .ready])
            let vm = player.vm
            let item = try await player.statuses.item(1)
            let menu = vm.session.work[.menu]
            try await releasePlaylist(player)
            await menu?.value

            player.statuses.report(.failed, for: item)
            await waitUntil { vm.route != nil && !vm.isLoading }

            #expect(vm.route?.description == "primaryHLS")
            #expect(vm.playerInfo?.hlsURL == (try ScriptedMedia.remote("own.m3u8")))
            #expect(vm.availableFormats.map(\.height) == [1080])
            #expect(Array(vm.hlsVariantURLs.keys) == [1080])
            vm.close()
        }

        @Test("Streams the codec setting has tried aren't tried again by the cascade")
        func answerIsTriedOnce() async throws {
            let player = ScriptedPlayer(items: [.failed, .failed], decoding: [.vp9])
            try await PlayerRoute.clientHLS.prepare(player, videoId: videoId)
            player.vm.load(video: PlaybackFixtures.video(videoId))
            await player.vm.session.loadTask?.value

            #expect(player.statuses.items.count == 1)
            #expect(
                await player.playerRequests(for: videoId).sorted()
                    == (["iOS \(videoId)"] + ScriptedPlayer.cascade(videoId)).sorted())
            #expect(player.vm.error != nil && !player.vm.isLoading)
            player.vm.close()
        }
    }
}
