import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// To find a file's tracks, AVFoundation reads through all of it, up to a gigabyte for 4K.
// load() writes the shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("A video loads the stream that plays and nothing beside it", .timeLimit(.minutes(1)))
    @MainActor
    struct PlayingStreamOnlyTests {
        private let videoId = "alone"

        /// Plays VisionOS' answer to the end of what the load does beside playing.
        private func play(formats: [VideoFormat], hls: URL?) async throws -> ScriptedPlayer {
            let player = ScriptedPlayer(items: [.ready])
            player.vm.settings.preferredQuality = .q1080
            await player.api.answer(.iOS, for: videoId, with: .failure(APIError.missingStreamURLs))
            await player.api.answer(
                .visionOS, for: videoId, with: ScriptedMedia.answer(videoId, formats: formats, hls: hls))
            player.vm.load(video: PlaybackFixtures.video(videoId))
            _ = try await player.statuses.item(1)
            await waitUntil { !player.vm.isLoading }
            for (kind, task) in player.vm.session.work where !kind.goesOnUnderPage { await task.value }
            return player
        }

        private func files() throws -> [VideoFormat] {
            [
                ScriptedMedia.h264(1080, url: try ScriptedMedia.copy("video.mp4")),
                ScriptedMedia.audio(url: try ScriptedMedia.copy("audio.m4a")),
            ]
        }

        @Test("An HLS stream has every quality itself, so the answer's files stay unread")
        func hls() async throws {
            let player = try await play(formats: try files(), hls: try ScriptedMedia.remote("visionos.m3u8"))
            #expect(player.tracks.loads == 0)
            player.vm.close()
        }

        @Test("With an HLS stream alone, no other client is asked for files")
        func hlsWithoutFiles() async throws {
            let player = try await play(formats: [], hls: try ScriptedMedia.remote("visionos.m3u8"))
            #expect(await player.playerRequests(for: videoId) == ["iOS \(videoId)", "VisionOS \(videoId)"])
            player.vm.close()
        }

        @Test("Separate files are read once")
        func separateFiles() async throws {
            let player = try await play(formats: try files(), hls: nil)
            #expect(player.tracks.loads == 1)
            player.vm.close()
        }
    }
}
