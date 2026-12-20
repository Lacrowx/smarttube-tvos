import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// Each route from `load()` to an item that plays, fails, never loads, or comes too late. The
// items' outcomes are scripted, so VP9 and AV1 run here although the Simulator can't decode them.
// load() writes the shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("Every route from load() to its item", .timeLimit(.minutes(1)))
    @MainActor
    struct PlayerRouteTests {
        private let videoId = "route"

        private func start(
            _ route: PlayerRoute, items: [ScriptedItemStatuses.Outcome],
            passing: Set<Duration> = [PlaybackTuning.itemStatusTimeout]
        ) async throws -> ScriptedPlayer {
            let player = ScriptedPlayer(items: items, decoding: route.codecs, passing: passing)
            try await route.prepare(player, videoId: videoId)
            player.vm.load(video: PlaybackFixtures.video(videoId))
            return player
        }

        @Test("An item that becomes ready ends the load", arguments: PlayerRoute.allCases)
        func ready(route: PlayerRoute) async throws {
            let player = try await start(route, items: [.ready, .ready])
            let vm = player.vm
            await vm.session.loadTask?.value
            let item = try await player.statuses.item(route.itemCount)
            await waitUntil { !vm.isLoading }

            #expect(vm.player.currentItem === item)
            #expect(vm.route?.description == route.label)
            #expect(vm.route?.audioOnly == (route == .audioOnly))
            #expect(vm.error == nil)
            #expect(player.statuses.items.count == route.itemCount)
            vm.close()
        }

        /// What a route whose item doesn't play does next, when nothing else plays either.
        private func expectUnplayable(_ player: ScriptedPlayer, items: Int) async {
            let vm = player.vm
            await waitUntil { !vm.isLoading && vm.error != nil }
            guard case .unavailable = vm.error as? APIError else {
                Issue.record("expected the unplayable error, got \(String(describing: vm.error))")
                return
            }
            #expect(
                await player.playerRequests(for: videoId) == ["iOS \(videoId)"] + ScriptedPlayer.cascade(videoId))
            #expect(player.statuses.items.count == items)
        }

        /// The routes with nothing of their own to fall back to, and how many items they try in
        /// all: the cascade asks iOS again and tries its stream once more.
        nonisolated private static let withoutFallback: [(PlayerRoute, Int)] = [
            (.regular, 2), (.clientHLS, 1), (.composition, 2),
        ]

        @Test("A failed item sends the load to the other sources", arguments: withoutFallback)
        func failed(route: PlayerRoute, items: Int) async throws {
            let player = try await start(route, items: [.failed, .failed])
            await expectUnplayable(player, items: items)
            player.vm.close()
        }

        @Test("An item that never loads does the same after its deadline", arguments: withoutFallback)
        func timedOut(route: PlayerRoute, items: Int) async throws {
            let player = try await start(route, items: [.neverReady, .neverReady])
            await expectUnplayable(player, items: items)
            player.vm.close()
        }

        @Test("When no source's stream plays, the TV sign-in's files do, without calling it a block")
        func signInIsTheLastResort() async throws {
            let player = ScriptedPlayer(
                items: [.failed, .ready], decoding: [.vp9], passing: [PlaybackTuning.itemStatusTimeout])
            let vm = player.vm
            try await PlayerRoute.webM.prepare(player, videoId: videoId)
            try await PlayerRoute.clientHLS.prepare(player, videoId: videoId)
            vm.load(video: PlaybackFixtures.video(videoId))
            let files = try await player.statuses.item(2)
            await waitUntil { !vm.isLoading }

            #expect(vm.player.currentItem === files)
            #expect(vm.route?.description == PlayerRoute.webM.label)
            #expect(vm.blockedNetworkRoute == nil)
            #expect(vm.error == nil)
            vm.close()
        }

        @Test(
            "Only a failed HLS stream forgets the qualities kept for its source",
            arguments: [(PlayerRoute.clientHLS, "VisionOS", false), (.composition, "iOS", true)])
        func failedStreamAndKeptQualities(route: PlayerRoute, source: String, keeps: Bool) async throws {
            let playlist = try ScriptedMedia.remote("1080.m3u8")
            HLSManifestCache.shared.store([1080: playlist], for: videoId, source: source)
            let player = try await start(route, items: [.failed, .failed])
            await waitUntil { !player.vm.isLoading && player.vm.error != nil }

            let kept = HLSManifestCache.shared.variants(for: videoId, source: source)
            #expect(kept == (keeps ? [1080: playlist] : nil))
            HLSManifestCache.shared.invalidate(for: videoId)
            player.vm.close()
        }

        @Test(
            "A WebM item that doesn't play shows the block, and asks nobody but the source already asked",
            arguments: [ScriptedItemStatuses.Outcome.failed, .neverReady])
        func webMShowsTheBlock(outcome: ScriptedItemStatuses.Outcome) async throws {
            let player = try await start(.webM, items: [outcome])
            let vm = player.vm
            await vm.session.loadTask?.value

            guard case .ipBlocked = vm.error as? APIError else {
                Issue.record("expected the block, got \(String(describing: vm.error))")
                return
            }
            #expect(
                await player.playerRequests(for: videoId).sorted()
                    == ["TVSignIn \(videoId)", "VisionOS \(videoId)", "iOS \(videoId)"])
            #expect(vm.webMRemuxServer == nil)
            #expect(!vm.isLoading)
            vm.close()
        }

        @Test(
            "An AV1 item that doesn't play makes way for the regular stream",
            arguments: [ScriptedItemStatuses.Outcome.failed, .neverReady])
        func av1FallsBack(outcome: ScriptedItemStatuses.Outcome) async throws {
            let player = try await start(.av1, items: [outcome, .ready])
            let vm = player.vm
            let regular = try await player.statuses.item(2)
            await waitUntil { !vm.isLoading }

            #expect(vm.player.currentItem === regular)
            #expect(vm.route?.description == "primaryHLS")
            #expect(vm.av1PlaylistLoader == nil)
            #expect(vm.error == nil)
            vm.close()
        }

        @Test(
            "An audio item that doesn't play gives the video back",
            arguments: [ScriptedItemStatuses.Outcome.failed, .neverReady])
        func audioOnlyFallsBack(outcome: ScriptedItemStatuses.Outcome) async throws {
            let player = try await start(.audioOnly, items: [.ready, outcome])
            let vm = player.vm
            await waitUntil { !vm.isAudioOnlyMode && !vm.isLoading }

            #expect(vm.player.currentItem === player.statuses.items[0])
            #expect(vm.route?.audioOnly == false)
            #expect(vm.error == nil)
            vm.close()
        }

        @Test("An item that becomes ready after another video started changes nothing", arguments: PlayerRoute.allCases)
        func replacedWhileItsItemLoads(route: PlayerRoute) async throws {
            let player = try await start(route, items: [], passing: [])
            let replacedLoad = player.vm.session.loadTask
            let item = try await player.statuses.item(route.itemCount)

            await player.loadNext()
            player.statuses.report(.readyToPlay, for: item)
            await replacedLoad?.value

            player.expectOnlyNext()
            player.vm.close()
        }

        @Test("Leaving the player while the item loads is no failure of the stream", arguments: PlayerRoute.allCases)
        func stoppedWhileItsItemLoads(route: PlayerRoute) async throws {
            let player = try await start(route, items: [], passing: [])
            let load = player.vm.session.loadTask
            _ = try await player.statuses.item(route.itemCount)

            player.vm.stop()
            await load?.value

            #expect(player.steps.filter { $0.contains("❌") } == [])
            #expect(player.vm.error == nil)
            #expect(!player.vm.isLoading)
            player.vm.close()
        }
    }
}
