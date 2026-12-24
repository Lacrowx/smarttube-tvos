import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// What replaces or interrupts a video that already plays: a quality pick, a page over the player,
// a stream that fails, and opening the same video again.
extension CurrentQueueStoreSharedSuites {
    @Suite("Changes to a playing video", .timeLimit(.minutes(1)))
    @MainActor
    struct PlayerSwitchTests {
        private let videoId = "playing"
        private var video: Video { PlaybackFixtures.video(videoId) }
        private static let allWaits: Set<Duration> = [PlaybackTuning.itemStatusTimeout]

        /// A player on which `route`'s first item plays; `then` is what becomes of the later ones.
        private func playing(
            _ route: PlayerRoute, then: [ScriptedItemStatuses.Outcome] = [], passing: Set<Duration> = [],
            displayHeight: Int = 2160
        ) async throws -> ScriptedPlayer {
            let player = ScriptedPlayer(
                items: [.ready] + then, decoding: route.codecs, passing: passing, displayHeight: displayHeight)
            player.stopTimeUpdates()
            try await route.prepare(player, videoId: videoId)
            player.vm.load(video: video)
            await player.vm.session.loadTask?.value
            await waitUntil { !player.vm.isLoading }
            try #require(player.vm.player.currentItem === player.statuses.items.first)
            return player
        }

        /// A player on a composition that also has a 720p file.
        private func playingFiles(
            then: [ScriptedItemStatuses.Outcome] = [], passing: Set<Duration> = []
        ) async throws -> (ScriptedPlayer, VideoFormat) {
            let player = ScriptedPlayer(items: [.ready] + then, passing: passing)
            let lower = ScriptedMedia.h264(720, url: try ScriptedMedia.copy("video.mp4"))
            await player.api.answer(
                .iOS, for: videoId,
                with: ScriptedMedia.answer(
                    videoId,
                    formats: [
                        ScriptedMedia.h264(1080, url: try ScriptedMedia.copy("video.mp4")), lower,
                        ScriptedMedia.audio(url: try ScriptedMedia.copy("audio.m4a")),
                    ]))
            player.vm.load(video: video)
            await player.vm.session.loadTask?.value
            try #require(player.vm.route?.description == "iOS" && !player.vm.isLoading)
            return (player, lower)
        }

        private func pick720() throws -> VideoFormat {
            ScriptedMedia.h264(720, url: try ScriptedMedia.remote("720.mp4"))
        }

        // MARK: Quality of an HLS stream

        @Test("A picked quality replaces the HLS item by one with that cap")
        func hlsSwitch() async throws {
            let player = try await playing(.regular, then: [.ready])
            let vm = player.vm
            vm.selectFormat(try pick720())
            let item = try await player.statuses.item(2)
            await waitUntil { !vm.isQualityChangePending }

            #expect(vm.player.currentItem === item)
            #expect(item.preferredMaximumResolution.height == 720)
            #expect(vm.selectedFormat?.height == 720)
            #expect(vm.error == nil)
            vm.close()
        }

        @Test("A picked quality that fails goes back to Auto")
        func hlsSwitchFails() async throws {
            let player = try await playing(.regular, then: [.failed, .ready])
            let vm = player.vm
            vm.selectFormat(try pick720())
            let item = try await player.statuses.item(3)
            await waitUntil { !vm.isQualityChangePending }

            #expect(vm.player.currentItem === item)
            #expect(item.preferredMaximumResolution == .zero)
            #expect(vm.selectedFormat == nil)
            #expect(vm.error == nil)
            vm.close()
        }

        @Test("Back to Auto the stream loads no more than the display shows, as at the start")
        func hlsAutoOnFullHD() async throws {
            let player = try await playing(.regular, then: [.ready, .failed, .ready], displayHeight: 1080)
            let vm = player.vm
            vm.selectFormat(nil)
            #expect(try await player.statuses.item(2).preferredMaximumResolution.height == 1080)
            await waitUntil { !vm.isQualityChangePending }

            vm.selectFormat(try pick720())
            #expect(try await player.statuses.item(4).preferredMaximumResolution.height == 1080)
            await waitUntil { !vm.isQualityChangePending }
            vm.close()
        }

        @Test("Auto that fails shows the error")
        func hlsAutoFails() async throws {
            let player = try await playing(.regular, then: [.failed])
            let vm = player.vm
            vm.selectFormat(nil)
            await waitUntil { vm.error != nil }

            #expect(!vm.isQualityChangePending)
            #expect(player.statuses.items.count == 2)
            vm.close()
        }

        @Test("A picked quality that never loads reloads the video with fresh addresses")
        func hlsSwitchTimesOut() async throws {
            let player = try await playing(.regular, then: [.neverReady, .ready], passing: Self.allWaits)
            let vm = player.vm
            vm.selectFormat(try pick720())
            let item = try await player.statuses.item(3)
            await waitUntil { !vm.isQualityChangePending && !vm.isLoading }

            #expect(vm.player.currentItem === item)
            #expect(vm.route?.description == "iOS[1]/HLS")
            #expect(await player.playerRequests(for: videoId).filter { $0.hasPrefix("iOS ") }.count == 2)
            #expect(vm.error == nil)
            vm.close()
        }

        @Test("A quality picked while paused leaves the video paused when it never loads")
        func pausedSwitchTimesOut() async throws {
            let player = try await playing(.regular, then: [.neverReady, .ready], passing: Self.allWaits)
            let vm = player.vm
            vm.player.pause()
            vm.isPlaying = false
            vm.selectFormat(try pick720())
            let item = try await player.statuses.item(3)
            await waitUntil { !vm.isQualityChangePending && !vm.isLoading }

            #expect(vm.player.currentItem === item)
            #expect(!vm.isPlaying && vm.player.rate == 0)
            vm.close()
        }

        @Test("An item switched in while paused that fails later is loaded again")
        func pausedSwitchFailsLater() async throws {
            let player = try await playing(.regular, then: [.ready, .ready])
            let vm = player.vm
            vm.player.pause()
            vm.isPlaying = false
            vm.selectFormat(try pick720())
            let switched = try await player.statuses.item(2)
            await waitUntil { !vm.isQualityChangePending }

            vm.recoverFromPlaybackFailure(of: switched, error: nil, trigger: "item failed", wasPlaying: false)
            let reloaded = try await player.statuses.item(3)
            await waitUntil { !vm.isQualityChangePending && !vm.isLoading }

            #expect(vm.player.currentItem === reloaded)
            #expect(!vm.isPlaying && vm.player.rate == 0)
            vm.close()
        }

        @Test("The H.264-capped retry plays at 1080p at most")
        func cappedSwitch() async throws {
            let player = try await playing(.regular, then: [.ready])
            player.vm.reloadHLSItemH264Capped(seekTo: 0)
            let item = try await player.statuses.item(2)

            #expect(player.vm.player.currentItem === item)
            #expect(item.preferredMaximumResolution.height == 1080)
            #expect(player.vm.error == nil)
            player.vm.close()
        }

        @Test("One that never loads reloads the video too")
        func cappedSwitchTimesOut() async throws {
            let player = try await playing(.regular, then: [.neverReady, .ready], passing: Self.allWaits)
            let vm = player.vm
            vm.reloadHLSItemH264Capped(seekTo: 0)
            let item = try await player.statuses.item(3)
            await waitUntil { !vm.isQualityChangePending && !vm.isLoading }

            #expect(vm.player.currentItem === item)
            #expect(vm.route?.description == "iOS[1]/HLS")
            #expect(vm.error == nil)
            vm.close()
        }

        @Test("A picked quality that is ready after another video started changes nothing", arguments: [false, true])
        func hlsSwitchReplaced(capped: Bool) async throws {
            let player = try await playing(.regular)
            if capped {
                player.vm.reloadHLSItemH264Capped(seekTo: 0)
            } else {
                player.vm.selectFormat(try pick720())
            }
            let item = try await player.statuses.item(2)

            await player.loadNext()
            player.statuses.report(.readyToPlay, for: item)

            player.expectOnlyNext()
            #expect(!player.vm.isQualityChangePending)
            player.vm.close()
        }

        @Test("Turning audio-only on while a picked quality loads ends that change")
        func audioOnlyDuringSwitch() async throws {
            let player = ScriptedPlayer(items: [.ready, .neverReady, .ready], passing: [])
            let vm = player.vm
            try await PlayerRoute.audioOnly.prepare(player, videoId: videoId)
            vm.isAudioOnlyMode = false
            vm.load(video: video)
            await waitUntil { !vm.isLoading }
            vm.selectFormat(try pick720())
            _ = try await player.statuses.item(2)
            try #require(vm.isQualityChangePending)

            vm.toggleAudioOnlyLive()
            let audio = try await player.statuses.item(3)

            #expect(vm.player.currentItem === audio)
            #expect(!vm.isQualityChangePending)
            vm.close()
        }

        // MARK: Quality of separate files

        @Test("A picked quality of separate files builds a new composition")
        func fileSwitch() async throws {
            let (player, lower) = try await playingFiles(then: [.ready])
            let vm = player.vm
            vm.selectFormat(lower)
            let item = try await player.statuses.item(2)
            await waitUntil { !vm.isQualityChangePending }

            #expect(vm.player.currentItem === item)
            #expect(item.asset is AVComposition)
            #expect(vm.session.lastAttemptedStreamURL == lower.url)
            #expect(vm.selectedFormat?.height == 720)
            vm.close()
        }

        @Test("Going back to a quality picked before composes it again, without loading its tracks anew")
        func fileSwitchBack() async throws {
            let (player, lower) = try await playingFiles(then: [.ready, .ready, .ready])
            let vm = player.vm
            for (number, format) in [(2, lower), (3, nil), (4, lower)] {
                vm.selectFormat(format)
                let item = try await player.statuses.item(number)
                await waitUntil { !vm.isQualityChangePending }
                #expect(vm.player.currentItem === item)
                // A switch that fails reloads the video, through "iOS[1]".
                #expect(vm.route?.description == "iOS")
            }
            #expect(player.tracks.loads == 3)
            vm.close()
        }

        @Test(
            "A composition for a picked quality that doesn't play reloads the video",
            arguments: [ScriptedItemStatuses.Outcome.failed, .neverReady])
        func fileSwitchFails(outcome: ScriptedItemStatuses.Outcome) async throws {
            let (player, lower) = try await playingFiles(then: [outcome, .ready], passing: Self.allWaits)
            let vm = player.vm
            vm.selectFormat(lower)
            let item = try await player.statuses.item(3)
            await waitUntil { !vm.isQualityChangePending && !vm.isLoading }

            #expect(vm.player.currentItem === item)
            #expect(vm.route?.description == "iOS[1]")
            #expect(vm.error == nil)
            vm.close()
        }

        @Test("Tracks that don't load in time reload the video too, which then can't play either")
        func fileSwitchTracksTimeOut() async throws {
            let (player, lower) = try await playingFiles()
            let vm = player.vm
            player.tracks.timeOut()
            vm.selectFormat(lower)
            await waitUntil { vm.error != nil }
            await vm.session.exhaustiveRetryTask?.value

            #expect(player.statuses.items.count == 1)
            #expect(!vm.isQualityChangePending && !vm.isLoading)
            vm.close()
        }

        @Test("A composition whose tracks load after another video started changes nothing")
        func fileSwitchReplacedWhileTracksLoad() async throws {
            let (player, lower) = try await playingFiles()
            await player.tracks.gate.hold("tracks 2")
            player.vm.selectFormat(lower)
            let change = player.vm.session.work[.qualitySwitch]
            await player.tracks.gate.arrival(at: "tracks 2")

            await player.loadNext()
            await player.tracks.gate.release("tracks 2")
            await change?.value

            player.expectOnlyNext()
            #expect(player.statuses.items.count == 1)
            player.vm.close()
        }

        @Test("A composition that is ready after another video started changes nothing")
        func fileSwitchReplacedWhileItemLoads() async throws {
            let (player, lower) = try await playingFiles()
            player.vm.selectFormat(lower)
            let change = player.vm.session.work[.qualitySwitch]
            let item = try await player.statuses.item(2)

            await player.loadNext()
            player.statuses.report(.readyToPlay, for: item)
            await change?.value

            player.expectOnlyNext()
            player.vm.close()
        }

        // MARK: A page over the player

        @Test("A playing video goes on with the same item after a page over it")
        func suspendAndResume() async throws {
            let player = try await playing(.composition)
            let vm = player.vm
            vm.suspend()
            #expect(!vm.isPlaying && vm.player.rate == 0)
            #expect(!vm.restartLoadStoppedBySuspend())

            vm.resume()

            #expect(vm.isPlaying && vm.player.rate == 1)
            #expect(player.statuses.items.count == 1)
            #expect(vm.player.currentItem === player.statuses.items[0])
            vm.close()
        }

        @Test(
            "A page over the player while its item loads: the way back loads it again", arguments: PlayerRoute.allCases)
        func suspendWhileItemLoads(route: PlayerRoute) async throws {
            let player = ScriptedPlayer(items: [], decoding: route.codecs, passing: [])
            let vm = player.vm
            try await route.prepare(player, videoId: videoId)
            vm.load(video: video)
            let load = vm.session.loadTask
            let item = try await player.statuses.item(route.itemCount)

            vm.suspend()
            player.statuses.report(.readyToPlay, for: item)
            await load?.value
            #expect(!vm.isPlaying && vm.player.rate == 0)
            #expect(vm.restartLoadStoppedBySuspend())

            let restarted = try await player.statuses.item(route.itemCount * 2)
            #expect(restarted !== item)
            #expect(vm.player.currentItem === restarted)
            vm.close()
        }

        @Test("A page over the player while a ready video still looks for its audio stream: loaded again too")
        func suspendWhileAudioIsLookedFor() async throws {
            let player = ScriptedPlayer(items: [.ready], passing: [])
            let vm = player.vm
            try await PlayerRoute.clientHLS.prepare(player, videoId: videoId)
            vm.isAudioOnlyMode = true
            await player.api.hold("AndroidVR \(videoId)")
            vm.load(video: video)
            let load = vm.session.loadTask
            await player.api.requestArrived("AndroidVR \(videoId)")
            try #require(!vm.isLoading)

            vm.suspend()
            await player.api.release("AndroidVR \(videoId)")
            await load?.value

            #expect(!vm.isPlaying && vm.player.rate == 0)
            #expect(vm.restartLoadStoppedBySuspend())
            vm.close()
        }

        // MARK: A stream that fails while it plays

        private func failMidPlay(_ player: ScriptedPlayer) throws {
            let item = try #require(player.vm.player.currentItem)
            player.vm.playingItem = item
            player.vm.currentTime = 7
            NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
        }

        @Test("A stream that fails while it plays is loaded again where it stopped")
        func midPlayFailure() async throws {
            let player = try await playing(.composition, then: [.ready])
            let vm = player.vm
            try failMidPlay(player)
            let item = try await player.statuses.item(2)
            await waitUntil { !vm.isLoading && !vm.isQualityChangePending }

            #expect(vm.player.currentItem === item)
            #expect(vm.route?.description == "iOS[1]")
            #expect(player.steps.contains { $0.contains("reload resumes at 7s") })
            #expect(vm.error == nil)
            vm.close()
        }

        @Test("The reload of a failed stream asks each other source once")
        func midPlayFailureAsksOnce() async throws {
            let player = ScriptedPlayer(items: [.ready, .ready], decoding: [.av1], passing: [])
            let vm = player.vm
            try await PlayerRoute.regular.prepare(player, videoId: videoId)
            vm.load(video: video)
            await vm.session.loadTask?.value
            await waitUntil { !vm.isLoading }
            let asked = await player.playerRequests(for: videoId).count

            try failMidPlay(player)
            _ = try await player.statuses.item(2)

            let reload = await player.playerRequests(for: videoId).dropFirst(asked)
            #expect(reload.filter { $0.hasPrefix("VisionOS ") }.count == 1)
            vm.close()
        }

        @Test("Separate files in a picked quality come back in it after a failure")
        func midPlayFailureKeepsPick() async throws {
            let (player, lower) = try await playingFiles(then: [.ready, .ready])
            let vm = player.vm
            vm.selectFormat(lower)
            _ = try await player.statuses.item(2)
            await waitUntil { !vm.isQualityChangePending }

            try failMidPlay(player)
            _ = try await player.statuses.item(3)
            await waitUntil { !vm.isLoading && !vm.isQualityChangePending }

            #expect(vm.session.lastAttemptedStreamURL == lower.url)
            #expect(vm.selectedFormat?.height == 720)
            vm.close()
        }

        @Test("A reload that is ready after another video started changes nothing")
        func midPlayReloadReplaced() async throws {
            let player = try await playing(.composition)
            try failMidPlay(player)
            let item = try await player.statuses.item(2)
            let reload = player.vm.session.exhaustiveRetryTask

            await player.loadNext()
            player.statuses.report(.readyToPlay, for: item)
            await reload?.value

            player.expectOnlyNext()
            #expect(!player.vm.isQualityChangePending)
            player.vm.close()
        }

        @Test("A seek still under way when another video starts doesn't move that video")
        func seekReplaced() async throws {
            let player = try await playing(.composition)
            let replaced = player.vm.session
            player.vm.seek(to: 1)
            await player.loadNext()
            await waitUntil { replaced.currentTime == 1 || player.vm.currentTime == 1 }

            #expect(player.vm.currentTime == 0)
            player.vm.close()
        }

        // MARK: The same video again

        @Test("A closed video opened again goes on with its item, and asks for nothing")
        func reopen() async throws {
            let player = try await playing(.composition)
            let vm = player.vm
            let asked = await player.playerRequests(for: videoId)
            vm.stop()
            vm.load(video: video)

            #expect(vm.player.currentItem === player.statuses.items[0])
            #expect(vm.isPlaying && vm.player.rate == 1 && !vm.isLoading)
            #expect(vm.route?.description == "iOS")
            #expect(vm.session.loadTask?.isCancelled == true)
            #expect(await player.playerRequests(for: videoId) == asked)
            vm.close()
        }

        /// Closes the video while `work` is held, opens it again, then lets the old work go on with
        /// `release`: the video must play on as if that had never been.
        private func reopen(
            _ player: ScriptedPlayer, during work: Task<Void, Never>?, release: () async -> Void
        ) async {
            let vm = player.vm
            let item = vm.player.currentItem
            let items = player.statuses.items.count
            let formats = vm.availableFormats.map(\.label)
            let route = vm.route?.description
            vm.stop()
            // The player's news of the pause comes a moment later.
            await waitUntil { vm.player.timeControlStatus == .paused }
            for _ in 0..<20 { await Task.yield() }
            vm.load(video: video)
            let asked = await player.playerRequests(for: videoId)
            await release()
            await work?.value

            #expect(vm.player.currentItem === item && player.statuses.items.count == items)
            #expect(vm.isPlaying && vm.player.rate == 1)
            #expect(!vm.isLoading && !vm.isQualityChangePending)
            #expect(vm.availableFormats.map(\.label) == formats)
            #expect(vm.route?.description == route)
            #expect(vm.session.savedPositionToRestore == nil)
            #expect(vm.error == nil)
            #expect(await player.playerRequests(for: videoId) == asked)
            vm.close()
        }

        @Test("A reload from before the video was closed changes nothing once it is open again")
        func reopenDuringReload() async throws {
            let player = try await playing(.composition)
            await player.api.hold("VisionOS \(videoId)")
            try failMidPlay(player)
            let reload = player.vm.session.exhaustiveRetryTask

            await player.api.requestArrived("VisionOS \(videoId)")

            await reopen(player, during: reload) { await player.api.release("VisionOS \(videoId)") }
        }

        @Test("Nor does a quality pick from before")
        func reopenDuringQualitySwitch() async throws {
            let (player, lower) = try await playingFiles()
            await player.tracks.gate.hold("tracks 2")
            player.vm.selectFormat(lower)
            let pick = player.vm.session.work[.qualitySwitch]
            await player.tracks.gate.arrival(at: "tracks 2")

            await reopen(player, during: pick) { await player.tracks.gate.release("tracks 2") }
        }

        @Test("One whose item failed meanwhile, or was never ready, is loaded anew", arguments: [true, false])
        func reopenWithoutAReadyItem(hadPlayed: Bool) async throws {
            let player = ScriptedPlayer(items: [hadPlayed ? .ready : .neverReady, .ready], passing: [])
            let vm = player.vm
            try await PlayerRoute.composition.prepare(player, videoId: videoId)
            vm.load(video: video)
            let first = try await player.statuses.item(1)
            if hadPlayed {
                await vm.session.loadTask?.value
                player.statuses.report(.failed, for: first)
            }
            vm.stop()
            vm.load(video: video)
            await vm.session.loadTask?.value

            #expect(player.statuses.items.count == 2)
            #expect(vm.player.currentItem === player.statuses.items[1])
            #expect(!vm.isLoading && vm.error == nil)
            vm.close()
        }
    }
}
