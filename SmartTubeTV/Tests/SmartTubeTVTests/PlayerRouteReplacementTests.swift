import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// What each route waits for before it has an item: an answer that comes too late, or not at all.
extension CurrentQueueStoreSharedSuites {
    @Suite("What each route waits for before its item", .timeLimit(.minutes(1)))
    @MainActor
    struct PlayerRouteReplacementTests {
        private let videoId = "waiting"
        private var video: Video { PlaybackFixtures.video(videoId) }

        /// Loads the video, lets the next one take over while `gate` holds `key`, then lets the
        /// replaced load go on.
        private func replace(_ player: ScriptedPlayer, while gate: Gate, holds key: String) async {
            await gate.hold(key)
            player.vm.load(video: video)
            let replacedLoad = player.vm.session.loadTask
            await gate.arrival(at: key)

            await player.loadNext()
            await gate.release(key)
            await replacedLoad?.value

            player.expectOnlyNext()
            #expect(player.statuses.items.isEmpty)
            player.vm.close()
        }

        /// The only answer is AndroidVR's, whose files the CDN marks `rqh=1`: they are probed first.
        private func probedComposition(_ player: ScriptedPlayer) async throws -> URL {
            let file = try ScriptedMedia.copy("video.mp4")
            let probed = try #require(URL(string: file.absoluteString + "?rqh=1"))
            await player.api.answer(.iOS, for: videoId, with: .failure(APIError.missingStreamURLs))
            await player.api.answer(
                .androidVR, for: videoId,
                with: ScriptedMedia.answer(
                    videoId,
                    formats: [
                        ScriptedMedia.h264(1080, url: probed),
                        ScriptedMedia.audio(url: try ScriptedMedia.copy("audio.m4a")),
                    ]))
            return probed
        }

        @Test("The prefetched data")
        func cacheComesTooLate() async throws {
            let player = ScriptedPlayer(items: [.ready])
            try await PlayerRoute.regular.prepare(player, videoId: videoId)
            await replace(player, while: player.cache.gate, holds: "consume \(videoId)")
        }

        @Test("Another client's HLS playlist")
        func playlistComesTooLate() async throws {
            let player = ScriptedPlayer(items: [.ready])
            try await PlayerRoute.clientHLS.prepare(player, videoId: videoId)
            await replace(player, while: player.http.gate, holds: "https://example.invalid/visionos.m3u8")
        }

        @Test("The probe of a composition's file")
        func probeComesTooLate() async throws {
            let player = ScriptedPlayer(items: [.ready])
            let probed = try await probedComposition(player)
            player.http.answer(probed, status: 206, with: Data())
            await replace(player, while: player.http.gate, holds: probed.absoluteString)
        }

        @Test("The tracks of a composition's files")
        func tracksComeTooLate() async throws {
            let player = ScriptedPlayer(items: [.ready])
            try await PlayerRoute.composition.prepare(player, videoId: videoId)
            await replace(player, while: player.tracks.gate, holds: "tracks 1")
        }

        @Test("The index of an AV1 file")
        func indexComesTooLate() async throws {
            let player = ScriptedPlayer(items: [.ready], decoding: [.av1])
            try await PlayerRoute.av1.prepare(player, videoId: videoId)
            await replace(player, while: player.http.gate, holds: "https://example.invalid/av1-2160.mp4")
        }

        @Test("The header of a WebM file")
        func headerComesTooLate() async throws {
            let player = ScriptedPlayer(items: [.ready], decoding: [.vp9])
            try await PlayerRoute.webM.prepare(player, videoId: videoId)
            await replace(player, while: player.http.gate, holds: "https://example.invalid/vp9-2160.webm")
        }

        @Test("A probed file plays when the CDN serves it, and is left alone when it doesn't", arguments: [206, 403])
        func probeDecides(status: Int) async throws {
            let player = ScriptedPlayer(items: [.ready])
            let probed = try await probedComposition(player)
            player.http.answer(probed, status: status, with: Data())
            player.vm.load(video: video)
            await player.vm.session.loadTask?.value
            await player.vm.session.exhaustiveRetryTask?.value

            #expect(
                player.http.requests == [.init(url: probed, range: "bytes=0-131071", connections: .probe)])
            #expect(player.vm.route?.description == (status == 206 ? "AndroidVR[1]" : nil))
            #expect(player.statuses.items.count == (status == 206 ? 1 : 0))
            player.vm.close()
        }

        @Test("A composition whose tracks don't load in time goes to the other sources")
        func tracksTimeOut() async throws {
            let player = ScriptedPlayer(items: [.ready])
            try await PlayerRoute.composition.prepare(player, videoId: videoId)
            player.tracks.timeOut()
            player.vm.load(video: video)
            await player.vm.session.loadTask?.value

            #expect(
                await player.playerRequests(for: videoId) == ["iOS \(videoId)"] + ScriptedPlayer.cascade(videoId))
            #expect(player.statuses.items.isEmpty)
            #expect(player.vm.error != nil && !player.vm.isLoading)
            player.vm.close()
        }

        @Test("An AV1 file without an index makes way for the regular stream")
        func indexRefused() async throws {
            let player = ScriptedPlayer(items: [.ready], decoding: [.av1])
            try await PlayerRoute.av1.prepare(player, videoId: videoId)
            player.http.answer(try ScriptedMedia.remote("av1-2160.mp4"), status: 403, with: Data())
            player.vm.load(video: video)
            await waitUntil { player.vm.route != nil && !player.vm.isLoading }

            #expect(player.vm.route?.description == "primaryHLS")
            #expect(player.statuses.items.count == 1)
            player.vm.close()
        }

        @Test("A WebM file the CDN doesn't have leaves the block shown")
        func headerRefused() async throws {
            let player = ScriptedPlayer(items: [.ready], decoding: [.vp9])
            try await PlayerRoute.webM.prepare(player, videoId: videoId)
            player.http.answer(try ScriptedMedia.remote("vp9-2160.webm"), status: 404, with: Data())
            player.vm.load(video: video)
            await player.vm.session.loadTask?.value

            guard case .ipBlocked = player.vm.error as? APIError else {
                Issue.record("expected the block, got \(String(describing: player.vm.error))")
                return
            }
            #expect(player.statuses.items.isEmpty)
            player.vm.close()
        }

        @Test("After two clients whose streams never come, the cascade asks no further one and shows the error")
        func silentClientsEndTheCascade() async throws {
            let player = ScriptedPlayer(items: [])
            await player.api.answer(.iOS, for: videoId, with: .failure(APIError.missingStreamURLs))
            for client in [FakePlaybackAPI.Client.visionOS, .iOSGoogleApp, .iOSProducer, .androidVR] {
                await player.api.answer(
                    client, for: videoId,
                    with: ScriptedMedia.answer(videoId, hls: try ScriptedMedia.remote("\(client.rawValue).m3u8")))
            }
            player.vm.load(video: video)
            await player.vm.session.loadTask?.value

            #expect(player.statuses.items.count == 2)
            #expect(
                await player.playerRequests(for: videoId)
                    == ["iOS", "VisionOS", "iOSGoogleApp"].map { "\($0) \(videoId)" })
            #expect(player.vm.error != nil && !player.vm.isLoading)
            player.vm.close()
        }
    }
}
