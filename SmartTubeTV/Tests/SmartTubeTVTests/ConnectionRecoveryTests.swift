import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// A playing video whose connection gets stuck slow: the speed test of the other server, and the
// reload from there. Each run has servers of its own, as `StreamHosts.shared` is the whole app's.
extension CurrentQueueStoreSharedSuites {
    @Suite("Recovering from a connection stuck slow", .timeLimit(.minutes(1)))
    @MainActor
    struct ConnectionRecoveryTests {
        private let videoId = "slow"
        private let server = UUID().uuidString.prefix(8).lowercased()
        private var video: Video { PlaybackFixtures.video(videoId) }

        /// A stream file on the first of two servers, or on an only one.
        private func file(mirrored: Bool = true) throws -> URL {
            let servers = mirrored ? "sn-\(server)a,sn-\(server)b" : "sn-\(server)a"
            return try #require(
                URL(
                    string:
                        "https://rr4---sn-\(server)a.googlevideo.com/videoplayback/mn/\(servers)/mvi/4/fvip/3/seg.ts"))
        }

        private func mirror() throws -> URL {
            try #require(
                URL(
                    string: "https://rr3---sn-\(server)b.googlevideo.com/videoplayback/mn/sn-\(server)a,sn-\(server)b"
                        + "/mvi/4/fvip/3/seg.ts"))
        }

        /// A player whose HLS stream plays and has its segments in `file`.
        /// `onlyOverIPv4`: the stream was issued to this network's IPv4 address.
        private func playing(
            _ file: URL, then: [ScriptedItemStatuses.Outcome], onlyOverIPv4: Bool = false
        ) async throws -> ScriptedPlayer {
            let player = ScriptedPlayer(items: [.ready] + then, passing: [])
            player.stopTimeUpdates()
            try await PlayerRoute.regular.prepare(player, videoId: videoId)
            await player.api.onlyOverIPv4 { _ in onlyOverIPv4 }
            player.vm.load(video: video)
            await player.vm.session.loadTask?.value
            await waitUntil { !player.vm.isLoading }
            keepsPlaying(player.vm)
            let playlist = try ScriptedMedia.remote("1080.m3u8")
            player.http.answer(playlist, status: 200, with: Data("#EXTM3U\n#EXTINF:5,\n\(file)\n".utf8))
            player.vm.hlsVariantURLs = [1080: playlist]
            return player
        }

        /// The item can't really play here. The rate drops once AVPlayer notices, which would count as paused
        /// and end the recovery; during an interruption it doesn't.
        private func keepsPlaying(_ vm: PlaybackViewModel) {
            vm.isHandlingAudioInterruption = true
            vm.isPlaying = true
        }

        /// The item's readings: 40 Mbit/s while an 8 Mbit/s quality plays, then 2 Mbit/s four times.
        private func getStuck(_ player: ScriptedPlayer) throws {
            let item = try #require(player.vm.player.currentItem)
            player.vm.currentTime = 7
            for (bytes, seconds) in [(5_000_000, 1), (5_250_000, 2), (5_500_000, 3), (5_750_000, 4), (6_000_000, 5)] {
                #expect(player.vm.connectionWatch.attempts == 0)
                player.vm.recoverIfStuckSlow(
                    after: .init(bytes: Int64(bytes), transferSeconds: Double(seconds), playingBitrate: 8_000_000),
                    of: item, for: video, now: Date())
            }
            #expect(player.vm.connectionWatch.attempts == 1)
        }

        /// Lets the speed test of `mirror` take a second for `bytes`.
        private func answerSpeedTest(
            _ player: ScriptedPlayer, of mirror: URL, status: Int = 206, bytes: Int
        ) async throws {
            player.http.answer(mirror, status: status, with: Data(count: bytes))
            await player.http.gate.hold(mirror.absoluteString)
            try getStuck(player)
            await player.http.gate.arrival(at: mirror.absoluteString)
            player.clock.advance(by: .seconds(1))
        }

        @Test(
            "A faster other server: the video is loaded again from there, where it stopped; one issued to IPv4 is tested over IPv4",
            arguments: [false, true])
        func reloadsFromTheMirror(onlyOverIPv4: Bool) async throws {
            let (file, mirror) = (try file(), try mirror())
            let player = try await playing(file, then: [.ready], onlyOverIPv4: onlyOverIPv4)
            let vm = player.vm
            try await answerSpeedTest(player, of: mirror, bytes: 2_000_000)
            #expect(
                player.http.requests.last
                    == .init(
                        url: mirror, range: "bytes=0-4194303", connections: onlyOverIPv4 ? .freshIPv4 : .fresh))
            await player.http.gate.release(mirror.absoluteString)
            let item = try await player.statuses.item(2)
            await vm.session.exhaustiveRetryTask?.value

            #expect(vm.player.currentItem === item)
            #expect(vm.route?.description == "iOS[1]/HLS")
            #expect(vm.session.stream?.loadsOverIPv4 == onlyOverIPv4)
            #expect(player.steps.contains { $0.contains("reload resumes at 7s") })
            #expect(StreamHosts.shared.reroute(file) == mirror)
            #expect(!vm.isQualityChangePending && !vm.isLoading && vm.error == nil)
            vm.close()
        }

        @Test(
            "An AV1 stream stays AV1, also one issued to IPv4, whose other server is tested over IPv4",
            arguments: [false, true])
        func reloadsAV1(onlyOverIPv4: Bool) async throws {
            let (file, mirror) = (try file(), try mirror())
            let player = ScriptedPlayer(items: [.ready, .ready], decoding: [.av1], passing: [])
            player.stopTimeUpdates()
            try await PlayerRoute.av1.prepare(player, videoId: videoId)
            await player.api.onlyOverIPv4 { _ in onlyOverIPv4 }
            let audio = try ScriptedMedia.remote("audio.m4a")
            for url in [file, mirror] {
                player.http.answer(url, status: 206, with: try ScriptedMedia.data("indexed.m4a"))
            }
            await player.api.answer(
                .visionOS, for: videoId,
                with: ScriptedMedia.answer(
                    videoId,
                    formats: [
                        ScriptedMedia.video(2160, codec: "video/mp4; codecs=\"av01.0.12M.08\"", url: file),
                        ScriptedMedia.audio(url: audio),
                    ]))
            let vm = player.vm
            vm.load(video: video)
            await vm.session.loadTask?.value
            try #require(vm.route?.isAV1 == true)
            keepsPlaying(vm)
            #expect(vm.session.stream?.loadsOverIPv4 == onlyOverIPv4)
            #expect(vm.watchesConnectionSpeed)
            try await answerSpeedTest(player, of: mirror, bytes: 2_000_000)
            #expect(player.http.requests.last?.connections == (onlyOverIPv4 ? .freshIPv4 : .fresh))
            await player.http.gate.release(mirror.absoluteString)
            let item = try await player.statuses.item(2)
            await vm.session.exhaustiveRetryTask?.value

            #expect(vm.player.currentItem === item)
            #expect(vm.route?.description == "VisionOS/AV1")
            #expect(vm.session.stream?.loadsOverIPv4 == onlyOverIPv4)
            #expect(!vm.isQualityChangePending)
            vm.close()
        }

        @Test(
            "Another server that is no faster, or refuses the file, changes nothing",
            arguments: [(206, 900_000), (403, 2_000_000)])
        func staysOnTheServer(status: Int, bytes: Int) async throws {
            let (file, mirror) = (try file(), try mirror())
            let player = try await playing(file, then: [])
            try await answerSpeedTest(player, of: mirror, status: status, bytes: bytes)
            await player.http.gate.release(mirror.absoluteString)
            await player.vm.session.exhaustiveRetryTask?.value

            #expect(player.steps.last?.contains("isn't faster") == true)
            #expect(player.statuses.items.count == 1)
            #expect(player.vm.player.currentItem === player.statuses.items[0])
            #expect(StreamHosts.shared.reroute(file) == file)
            player.vm.close()
        }

        @Test("A file on one server only is left alone")
        func noMirror() async throws {
            let player = try await playing(try file(mirrored: false), then: [])
            try getStuck(player)
            await player.vm.session.exhaustiveRetryTask?.value

            #expect(player.steps.last?.contains("no other server") == true)
            #expect(!player.http.requests.contains { $0.connections == .fresh })
            #expect(player.statuses.items.count == 1)
            player.vm.close()
        }

        @Test("A speed test that ends after another video started changes nothing")
        func replacedDuringTheSpeedTest() async throws {
            let (file, mirror) = (try file(), try mirror())
            let player = try await playing(file, then: [.ready])
            try await answerSpeedTest(player, of: mirror, bytes: 2_000_000)
            let recovery = player.vm.session.exhaustiveRetryTask

            await player.loadNext()
            await player.http.gate.release(mirror.absoluteString)
            await recovery?.value

            player.expectOnlyNext()
            #expect(StreamHosts.shared.reroute(file) == file)
            player.vm.close()
        }

        @Test("A reload from the other server that is ready after another video started changes nothing")
        func replacedDuringTheReload() async throws {
            let mirror = try mirror()
            let player = try await playing(try file(), then: [])
            try await answerSpeedTest(player, of: mirror, bytes: 2_000_000)
            let recovery = player.vm.session.exhaustiveRetryTask
            await player.http.gate.release(mirror.absoluteString)
            let item = try await player.statuses.item(2)

            await player.loadNext()
            player.statuses.report(.readyToPlay, for: item)
            await recovery?.value

            player.expectOnlyNext()
            #expect(!player.vm.isQualityChangePending)
            player.vm.close()
        }
    }
}
