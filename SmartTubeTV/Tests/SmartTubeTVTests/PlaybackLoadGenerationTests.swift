import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// load() writes the shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("Tasks of a replaced load write no state")
    @MainActor
    struct PlaybackLoadGenerationTests {
        @MainActor final class Box { var value: Bool? }

        @Test("A fallback for the last video that answers after the next load writes nothing")
        func staleFallbackWritesNothing() async throws {
            let api = FakePlaybackAPI()
            let first = PlaybackFixtures.video("first")
            let second = PlaybackFixtures.video("second")
            // Only a muxed file and no HLS: the first load goes to the cascade, whose VisionOS
            // answer (an HLS stream with an H.264 format) arrives after the second load began.
            let muxed = VideoFormat(
                label: "360p", width: 640, height: 360, fps: 30,
                mimeType: "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"",
                url: try #require(URL(string: "https://example.invalid/muxed.mp4")))
            let h264 = VideoFormat(
                label: "1080p", width: 1920, height: 1080, fps: 30, mimeType: "video/mp4; codecs=\"avc1.640028\"",
                url: try #require(URL(string: "https://example.invalid/1080.mp4")))
            await api.answer(
                .iOS, for: first.id,
                with: .success(
                    PlayerInfo(
                        video: first, formats: [muxed], hlsURL: nil, dashURL: nil, captionTracks: [],
                        trackingURLs: nil, endCards: [])))
            await api.answer(
                .visionOS, for: first.id,
                with: .success(
                    PlayerInfo(
                        video: Video(id: first.id, title: "VisionOS first", channelTitle: "Channel"), formats: [h264],
                        hlsURL: URL(string: "https://example.invalid/first.m3u8"), dashURL: nil, captionTracks: [],
                        trackingURLs: nil, endCards: [])))
            await api.answer(
                .iOS, for: second.id, with: .success(PlaybackFixtures.streamlessInfo(second.id, from: "second")))
            await api.hold("VisionOS \(first.id)")
            let vm = PlaybackFixtures.player(api: api)

            vm.load(video: first)
            let firstLoad = vm.session.loadTask
            await api.requestArrived("VisionOS \(first.id)")
            vm.load(video: second)
            await vm.session.loadTask?.value
            await api.release("VisionOS \(first.id)")
            await firstLoad?.value

            #expect(vm.currentVideo?.id == second.id)
            #expect(vm.playerInfo?.video.title == "second")
            #expect(vm.availableFormats.isEmpty)
            #expect(vm.hlsVariantURLs.isEmpty)
            #expect(vm.player.currentItem == nil)
            #expect(!vm.isLoading)
        }

        @Test("close() ends the tasks bound to the load before it; tasks bound after it go on")
        func closeEndsBoundTasks() async {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            let video = PlaybackFixtures.video("v")
            vm.currentVideo = video
            let (gate, opener) = AsyncStream.makeStream(of: Void.self)
            let stale = Box()
            let fresh = Box()

            let staleTask = vm.loadBoundTask {
                for await _ in gate { break }
                stale.value = vm.isCurrentLoad(video)
            }
            vm.close()
            let freshTask = vm.loadBoundTask { fresh.value = vm.isCurrentLoad(video) }
            opener.yield()
            opener.finish()
            await staleTask.value
            await freshTask.value

            #expect(stale.value == false)
            #expect(fresh.value == true)
        }

        @Test("Once the player has closed, a task not bound to a load writes nothing")
        func closeEndsUnboundTasks() async {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            let video = PlaybackFixtures.video("v")
            vm.currentVideo = video
            let unbound = Box()

            vm.close()
            await Task { unbound.value = vm.isCurrentLoad(video) }.value

            #expect(unbound.value == false)
        }

        @Test("A task started from a replaced load's task works for that load, not the current one")
        func nestedTaskKeepsItsLoad() async {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            let video = PlaybackFixtures.video("v")
            vm.currentVideo = video
            let (gate, opener) = AsyncStream.makeStream(of: Void.self)
            let nested = Box()

            let staleTask = vm.loadBoundTask {
                for await _ in gate { break }
                await vm.loadBoundTask { nested.value = vm.isCurrentLoad(video) }.value
            }
            // What the same-video re-open of a parked item does.
            vm.session.generation &+= 1
            opener.yield()
            opener.finish()
            await staleTask.value

            #expect(nested.value == false)
        }

        @Test("A reload for a replaced load writes nothing and asks nobody")
        func staleReloadWritesNothing() async {
            let api = FakePlaybackAPI()
            let vm = PlaybackFixtures.player(api: api)
            let video = PlaybackFixtures.video("v")
            vm.currentVideo = video
            vm.currentTime = 30
            vm.session.generation = 2
            vm.session.savedPositionToRestore = 600

            await vm.task(forLoad: 1) {
                await vm.retryWith403Recovery(video: video, originalError: nil)
                await vm.reloadInPlace(video: video, originalError: nil)
            }.value

            #expect(vm.session.savedPositionToRestore == 600)
            #expect(await api.requests.isEmpty)
        }

        @Test("A fallback that started for a replaced load starts no upgrade for the next one")
        func staleStartIsNoStart() async throws {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            let first = PlaybackFixtures.video("first")
            let info = PlaybackFixtures.streamlessInfo(first.id, from: "AndroidVR")
            let route = PlaybackRoute(.attempt(StreamAttempt(.androidVR, .cascade(pass: 1))))
            let parked = AVPlayerItem(asset: AVMutableComposition())
            vm.currentVideo = first
            vm.player.replaceCurrentItem(with: parked)
            vm.session.generation = 2
            let started = Box()

            await vm.task(forLoad: 1) {
                started.value = await vm.didStartPlayback(parked, video: first, info: info, route: route)
            }.value
            #expect(started.value == true, "stopped, but the item is still the player's")

            vm.player.replaceCurrentItem(with: AVPlayerItem(asset: AVMutableComposition()))
            await vm.task(forLoad: 1) {
                started.value = await vm.didStartPlayback(parked, video: first, info: info, route: route)
            }.value
            #expect(started.value == false)
        }

        @Test("A new load stops the last item's status and duration observers")
        func loadStopsItemObservers() async {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            let (gate, opener) = AsyncStream.makeStream(of: Void.self)
            defer { opener.finish() }
            let itemObserver = Task<Void, Never> { for await _ in gate {} }
            let durationObserver = Task<Void, Never> { for await _ in gate {} }
            vm.itemObserverTask = itemObserver
            vm.durationObserverTask = durationObserver

            vm.load(video: PlaybackFixtures.video("next"))

            #expect(itemObserver.isCancelled)
            #expect(durationObserver.isCancelled)
            await vm.session.loadTask?.value
        }

        @Test("A new load and stop() cancel the background quality upgrade")
        func loadAndStopCancelTheUpgrade() async {
            let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
            // Each stands for an upgrade still running: it ends only when cancelled.
            let (firstGate, firstOpener) = AsyncStream.makeStream(of: Void.self)
            let (secondGate, secondOpener) = AsyncStream.makeStream(of: Void.self)
            defer {
                firstOpener.finish()
                secondOpener.finish()
            }
            let first = Task<Void, Never> { for await _ in firstGate {} }
            vm.session.backgroundUpgradeTask = first
            vm.load(video: PlaybackFixtures.video("next"))
            #expect(first.isCancelled)

            let second = Task<Void, Never> { for await _ in secondGate {} }
            vm.session.backgroundUpgradeTask = second
            vm.stop()
            #expect(second.isCancelled)
            await vm.session.loadTask?.value
        }
    }
}
