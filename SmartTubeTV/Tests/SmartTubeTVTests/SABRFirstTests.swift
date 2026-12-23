import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// Every video starts with a SABR stream; the streams with addresses are the backup. load() writes the shared queue
// store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("SABR before the other streams", .timeLimit(.minutes(1)))
    @MainActor
    struct SABRFirstTests {
        private let videoId = "sabr-first"
        private let http = SABRServer()

        nonisolated private static let h264 = "video/mp4; codecs=\"avc1.640028\""
        nonisolated private static let previews = SABRStream.format(133, height: 240, h264)

        /// The stereo sound in `language`, or the only one.
        private static func audio(_ itag: Int, in language: String? = nil, isOriginal: Bool = true) -> SABRStream.Format
        {
            var description = SABRStream.format(itag, "audio/mp4; codecs=\"mp4a.40.2\"").description
            if let language { (description.audioLanguage, description.isOriginalAudio) = (language, isOriginal) }
            return SABRStream.Format(
                id: SABRStream.FormatID(itag: itag, lastModified: 1, tags: nil), description: description)
        }

        /// - Parameter languages: the sound's, the original first; none for a video with one track.
        private func answer(
            height: Int = 1080, languages: [String] = [], hls: URL? = nil, at address: String = "sabr"
        ) throws -> PlayerInfo {
            let sound =
                languages.isEmpty
                ? [Self.audio(140)]
                : languages.enumerated().map { Self.audio(140 + $0, in: $1, isOriginal: $0 == 0) }
            let formats = [SABRStream.format(137, height: height, Self.h264), Self.previews] + sound
            let start = try ScriptedMedia.data("indexed.m4a").prefix(764)
            for format in formats { http.serve(header: start, of: format) }
            return PlayerInfo(
                video: Video(id: videoId, title: address, channelTitle: ""),
                sabr: .scripted(formats, at: try ScriptedMedia.remote(address)), hlsURL: hls, captionTracks: [],
                trackingURLs: nil, endCards: [])
        }

        /// A player whose regular stream plays.
        private func player(
            items: [ScriptedItemStatuses.Outcome] = [.ready], decoding: [AppSettings.TVVideoCodec] = [],
            passing: Set<Duration> = [PlaybackTuning.itemStatusTimeout]
        ) async throws -> ScriptedPlayer {
            let player = ScriptedPlayer(items: items, decoding: decoding, passing: passing, http: http)
            await player.api.answer(
                .iOS, for: videoId, with: ScriptedMedia.answer(videoId, hls: try ScriptedMedia.copy("video.mp4")))
            return player
        }

        private func cached(_ info: PlayerInfo) -> CachedVideoData {
            CachedVideoData(
                playerInfo: info, trackingURLs: nil, nextInfo: nil, endCards: nil, sponsorSegments: nil,
                deArrowBranding: nil, staleFields: [])
        }

        private func play(_ player: ScriptedPlayer, _ video: Video? = nil) async {
            player.vm.load(video: video ?? PlaybackFixtures.video(videoId))
            await player.vm.session.loadTask?.value
            await player.vm.session.exhaustiveRetryTask?.value
            await waitUntil { !player.vm.isLoading }
        }

        @Test("The first client's stream plays, no other stream is asked for, and the answer is kept")
        func playsFirst() async throws {
            let player = try await player()
            await player.api.answerSABR(
                .iOSGoogleApp, with: .success(try answer(hls: try ScriptedMedia.remote("hls.m3u8"))))
            await play(player)
            #expect(player.vm.route?.stream == .sabr(.iOSGoogleApp))
            #expect(await player.api.sabrRequests == [.iOSGoogleApp])
            #expect(await player.playerRequests(for: videoId).isEmpty)
            #expect(await player.cache.storedPlayerInfoIds == [videoId])
            // A quality change or audio-only would play it instead.
            #expect(player.vm.playerInfo?.hlsURL == nil)
            player.vm.close()
        }

        @Test("A stream that doesn't start makes way for the regular one, where the video was left")
        func backup() async throws {
            let player = try await player(items: [.failed, .ready])
            await player.api.answerSABR(.iOSGoogleApp, with: .success(try answer()))
            player.vm.load(video: PlaybackFixtures.video(videoId))
            player.vm.session.savedPositionToRestore = 70
            await player.vm.session.loadTask?.value
            _ = try await player.statuses.item(2)
            await waitUntil { !player.vm.isLoading }
            #expect(player.vm.route?.description == "primaryHLS")
            #expect(await player.playerRequests(for: videoId) == ["iOS \(videoId)"])
            #expect(await player.cache.storedPlayerInfoIds == [videoId])
            player.vm.close()
        }

        @Test(
            "A stream of which nothing comes makes way for the regular one, and no other client is asked",
            arguments: [false, true])
        func silentStream(isPrefetched: Bool) async throws {
            let player = try await player(items: [.neverReady, .ready], passing: [])
            if isPrefetched { await player.cache.preload(cached(try answer(at: "prefetched")), for: videoId) }
            await player.api.answerSABR(.iOSGoogleApp, with: .success(try answer(at: "new")))
            await player.api.answerSABR(.visionOS, with: .success(try answer(at: "VisionOS")))
            player.vm.load(video: PlaybackFixtures.video(videoId))
            let item = try await player.statuses.item(1)
            http.timeOut(SABRStream.format(137, Self.h264))
            // One the item's own player doesn't ask for.
            let playlist = try #require((item.asset as? AVURLAsset)?.url)
            let segment = playlist.deletingLastPathComponent().appending(path: "0/2.m4s")
            for _ in 0..<2 { _ = try await URLSession.shared.data(from: segment) }
            _ = try await player.statuses.item(2)
            await waitUntil { !player.vm.isLoading }
            #expect(player.vm.route?.description == "primaryHLS")
            #expect(await player.api.sabrRequests == (isPrefetched ? [] : [.iOSGoogleApp]))
            player.vm.close()
        }

        @Test("A client whose request times out doesn't have the others asked before the regular stream")
        func silentRequest() async throws {
            let player = try await player()
            await player.api.answerSABR(.iOSGoogleApp, with: .failure(URLError(.timedOut)))
            await player.api.answerSABR(.visionOS, with: .success(try answer()))
            await play(player)
            #expect(player.vm.route?.description == "primaryHLS")
            #expect(await player.api.sabrRequests == [.iOSGoogleApp])
            player.vm.close()
        }

        @Test("When only the first client is refused, the next video asks all of them again")
        func oneClientRefused() async throws {
            let player = try await player()
            await player.api.answerSABR(.iOSGoogleApp, with: .failure(APIError.ipBlocked("blocked")))
            await player.api.answerSABR(.visionOS, with: .success(try answer()))
            await play(player)
            #expect(player.vm.route?.stream == .sabr(.visionOS))
            #expect(await !player.cache.isPausedForNetworkBlock)
            player.vm.close()
        }

        @Test("So does one after which the regular request was served")
        func servedByTheRegularRequest() async throws {
            let player = try await player()
            await player.api.answerSABR(.iOSGoogleApp, with: .failure(APIError.ipBlocked("blocked")))
            await play(player)
            #expect(player.vm.route?.description == "primaryHLS")
            #expect(await !player.cache.isPausedForNetworkBlock)
            player.vm.close()
        }

        @Test("Or one of the backup clients")
        func servedByABackupClient() async throws {
            let player = try await player()
            await player.api.answerSABR(.iOSGoogleApp, with: .failure(APIError.ipBlocked("blocked")))
            await player.api.answer(.iOS, for: videoId, with: .failure(APIError.missingStreamURLs))
            await player.api.answer(
                .iOSProducer, for: videoId, with: ScriptedMedia.answer(videoId, hls: try ScriptedMedia.remote("p.m3u8"))
            )
            await play(player)
            #expect(await !player.cache.isPausedForNetworkBlock)
            player.vm.close()
        }

        @Test("A prefetched answer plays without a request, and one that fails is asked for anew")
        func prefetched() async throws {
            for outcomes in [[ScriptedItemStatuses.Outcome.ready], [.failed, .ready]] {
                let player = try await player(items: outcomes)
                await player.cache.preload(cached(try answer(at: "prefetched")), for: videoId)
                await player.api.answerSABR(.iOSGoogleApp, with: .success(try answer(at: "new")))
                await play(player)
                #expect(player.vm.playerInfo?.video.title == (outcomes.count == 1 ? "prefetched" : "new"))
                #expect(await player.api.sabrRequests == (outcomes.count == 1 ? [] : [.iOSGoogleApp]))
                player.vm.close()
            }
        }

        @Test("A prefetched regular answer says that the first client has no stream, and is the backup")
        func prefetchedRegularAnswer() async throws {
            let player = try await player()
            let regular = try ScriptedMedia.answer(videoId, hls: try ScriptedMedia.copy("video.mp4")).get()
            await player.cache.preload(cached(regular), for: videoId)
            await play(player)
            #expect(player.vm.route?.description == "primaryHLS")
            #expect(await player.api.sabrRequests == [.visionOS, .iOSProducer])
            #expect(await player.playerRequests(for: videoId).isEmpty)
            player.vm.close()
        }

        @Test(
            "A client with 1080p at most waits until nothing else plays a video that has more", arguments: [2160, 1080])
        func highDefinitionOnly(height: Int) async throws {
            let player = try await player(items: [.failed, .ready], decoding: [.vp9], passing: [])
            await player.api.answerSABR(.iOSGoogleApp, with: .success(try answer(height: height)))
            await player.api.answerSABR(.iOSProducer, with: .success(try answer(at: "1080p")))
            await play(player)
            #expect(
                player.vm.route?.description == (height == 2160 ? "primaryHLS" : "iOSProducer/SABR"))
            player.vm.close()
        }

        @Test("Another client's answer that failed is the backup's too, without a second request")
        func reusesTheAnswer() async throws {
            let player = try await player(items: [.failed, .ready], decoding: [.vp9])
            let hls = try ScriptedMedia.remote("visionos.m3u8")
            await player.api.answerSABR(.visionOS, with: .success(try answer(height: 2160, hls: hls)))
            await play(player)
            #expect(player.vm.route?.description == "VisionOS/HLS")
            #expect(player.vm.playerInfo?.sabr == nil)
            #expect(await !player.playerRequests(for: videoId).contains("VisionOS \(videoId)"))
            player.vm.close()
        }

        @Test("With every later request refused, the first client's own HLS stream is the backup")
        func laterRequestsRefused() async throws {
            let player = try await player(items: [.failed, .ready], passing: [])
            let blocked = Result<PlayerInfo, any Error>.failure(APIError.ipBlocked("blocked"))
            await player.api.answerSABR(
                .iOSGoogleApp, with: .success(try answer(hls: try ScriptedMedia.remote("google.m3u8"))))
            await player.api.answerSABR(.visionOS, with: blocked)
            await player.api.answer(.iOS, for: videoId, with: blocked)
            await play(player)
            #expect(player.vm.route?.description == "iOSGoogleApp[1]/HLS")
            #expect(await !player.playerRequests(for: videoId).contains("iOSGoogleApp \(videoId)"))
            #expect(await !player.cache.isPausedForNetworkBlock)
            player.vm.close()
        }

        @Test("A stream that fails while it plays: one refused client doesn't keep the others from being the backup")
        func midPlayWithOneClientRefused() async throws {
            let player = try await player(items: [.ready, .ready])
            let blocked = Result<PlayerInfo, any Error>.failure(APIError.ipBlocked("blocked"))
            await player.api.answerSABR(.iOSGoogleApp, with: .success(try answer()))
            await player.api.answerSABR(.visionOS, with: blocked)
            await player.api.answer(.visionOS, for: videoId, with: blocked)
            await player.api.answer(
                .iOSGoogleApp, for: videoId,
                with: ScriptedMedia.answer(videoId, hls: try ScriptedMedia.copy("video.mp4")))
            await play(player)
            let failed = try await player.statuses.item(1)
            player.vm.playingItem = failed
            player.vm.recoverFromPlaybackFailure(of: failed, error: nil, trigger: "failed to play to end")
            _ = try await player.statuses.item(2)
            await player.vm.session.exhaustiveRetryTask?.value
            #expect(player.vm.route?.description == "iOSGoogleApp[1]/HLS")
            #expect(player.vm.error == nil)
            player.vm.close()
        }

        @Test("An answer that hides the dubs plays only when no client lists them", arguments: [true, false])
        func dubs(areListed: Bool) async throws {
            let player = try await player()
            await player.api.answerSABR(.iOSGoogleApp, with: .success(try answer(languages: ["en-US"])))
            if areListed {
                await player.api.answerSABR(.visionOS, with: .success(try answer(languages: ["en-US", "de", "fr"])))
            }
            await play(player)
            #expect(player.vm.route?.stream == .sabr(areListed ? .visionOS : .iOSGoogleApp))
            #expect(await player.api.sabrRequests == [.iOSGoogleApp, .visionOS])
            #expect(await player.playerRequests(for: videoId).isEmpty)
            player.vm.close()
        }

        @Test("The playlist has the sound in every language, and scrub previews")
        func playlist() async throws {
            let player = try await player()
            await player.api.answerSABR(.iOSGoogleApp, with: .success(try answer(languages: ["en-US", "de"])))
            await play(player)
            let asset = try #require(player.vm.player.currentItem?.asset as? AVURLAsset)
            let playlist = try await text(at: asset.url)
            #expect(playlist.contains("LANGUAGE=\"en-US\",DEFAULT=YES,AUTOSELECT=YES,URI=\"2/media.m3u8\""))
            #expect(playlist.contains("LANGUAGE=\"de\",DEFAULT=NO,AUTOSELECT=NO,URI=\"3/media.m3u8\""))
            #expect(playlist.contains(/#EXT-X-I-FRAME-STREAM-INF:.*URI="4\/media.m3u8"/))
            // AVPlayer asks for these only when it needs them.
            let folder = asset.url.deletingLastPathComponent()
            #expect(try await text(at: folder.appending(path: "3/media.m3u8")).contains("\n0.m4s\n"))
            let previews = try await text(at: folder.appending(path: "4/media.m3u8"))
            #expect(previews.contains("#EXT-X-I-FRAMES-ONLY"))
            #expect(previews.contains("\nytpreviews://previews/4/0.m4s\n"))
            player.vm.close()
        }

        @Test("Audio-only plays the sound of the stream, without asking for a file of its own")
        func audioOnly() async throws {
            let player = try await player(items: [.ready, .ready])
            await player.api.answerSABR(.iOSGoogleApp, with: .success(try answer()))
            player.vm.isAudioOnlyMode = true
            await play(player)
            let sound = try await player.statuses.item(2)
            await waitUntil { player.vm.route?.audioOnly == true }
            #expect((sound.asset as? AVURLAsset)?.url.path() == "/2/media.m3u8")
            #expect(await player.playerRequests(for: videoId).isEmpty)
            player.vm.close()
        }

        @Test("Audio-only turned off after the video failed loads the same kind of stream again")
        func audioOnlyEndsAfterAFailure() async throws {
            let player = try await player(items: [.ready, .ready, .ready])
            await player.api.answerSABR(
                .iOSGoogleApp, with: .success(try answer(hls: try ScriptedMedia.remote("hls.m3u8"))))
            player.vm.isAudioOnlyMode = true
            await play(player)
            let video = try await player.statuses.item(1)
            await waitUntil { player.vm.route?.audioOnly == true }
            player.statuses.report(.failed, for: video)
            player.vm.toggleAudioOnlyLive()
            await player.vm.session.exhaustiveRetryTask?.value
            #expect(await player.api.sabrRequests == [.iOSGoogleApp, .iOSGoogleApp])
            #expect(player.vm.route == PlaybackRoute(.sabr(.iOSGoogleApp)))
            #expect(await player.playerRequests(for: videoId).isEmpty)
            player.vm.close()
        }

        private func text(at url: URL) async throws -> String {
            try #require(String(bytes: try await URLSession.shared.data(from: url).0, encoding: .utf8))
        }

        @Test("A live stream without one ends the asking, and its regular stream plays", arguments: [true, false])
        func liveWithoutStream(isKnown: Bool) async throws {
            let player = try await player()
            var regular = try ScriptedMedia.answer(videoId, hls: try ScriptedMedia.remote("live.m3u8")).get()
            regular.isLiveNow = true
            await player.api.answerSABR(.iOSGoogleApp, with: .success(regular))
            var video = PlaybackFixtures.video(videoId)
            video.isLive = isKnown
            await play(player, video)
            #expect(player.vm.route?.description == "primaryHLS")
            #expect(await player.api.sabrRequests == [.iOSGoogleApp])
            player.vm.close()
        }

        @Test("A live stream plays, and its connection is watched")
        func live() async throws {
            let player = ScriptedPlayer(items: [.ready], http: try LiveSABRServer(newest: 5))
            let info = PlayerInfo(
                video: Video(id: videoId, title: "", channelTitle: "", isLive: true), sabr: LiveSABRServer.stream,
                captionTracks: [], trackingURLs: nil, endCards: [])
            await player.api.answerSABR(.iOSGoogleApp, with: .success(info))
            var video = PlaybackFixtures.video(videoId)
            video.isLive = true
            await play(player, video)
            #expect(player.vm.route?.stream == .sabr(.iOSGoogleApp))
            #expect(player.vm.availableFormats.map(\.height) == [1080])
            #expect(player.vm.watchesConnectionSpeed)
            #expect(await player.playerRequests(for: videoId).isEmpty)
            player.vm.close()
        }

        /// A stream's address on the first and on the second of its two servers.
        private func twoServers() throws -> (first: URL, second: URL) {
            let server = UUID().uuidString.prefix(8).lowercased()
            let names = "?mn=sn-\(server)a,sn-\(server)b&mvi=4&fvip=3"
            let first = try #require(URL(string: "https://rr4---sn-\(server)a.googlevideo.com/videoplayback\(names)"))
            let second = try #require(URL(string: "https://rr3---sn-\(server)b.googlevideo.com/videoplayback\(names)"))
            return (first, second)
        }

        @Test("A stream stuck slow plays on over a new connection, and from the other server when that is slow too")
        func stuckSlow() async throws {
            let (first, second) = try twoServers()
            let info = try answer()
            info.sabr?.move(to: first)
            let player = try await player(items: [.ready, .ready])
            await player.api.answerSABR(.iOSGoogleApp, with: .success(info))
            await play(player)
            let item = try #require(player.vm.player.currentItem)
            // The item can't really play here, which would count as paused; during an interruption it doesn't.
            player.vm.isHandlingAudioInterruption = true
            player.vm.isPlaying = true
            // 40 Mbit/s while an 8 Mbit/s quality plays, then 2 Mbit/s.
            var read = (bytes: Int64(5_000_000), seconds: 1.0)
            func takeReading() {
                player.vm.recoverIfStuckSlow(
                    after: .init(bytes: read.bytes, transferSeconds: read.seconds, playingBitrate: 8_000_000),
                    of: item, for: player.vm.session, now: Date())
                read = (read.bytes + 250_000, read.seconds + 1)
            }
            for _ in 0..<5 { takeReading() }
            #expect(http.renewals == 1)
            #expect(info.sabr?.url == first)
            for _ in 0..<4 { takeReading() }
            #expect(http.renewals == 2)
            #expect(info.sabr?.url == second)
            #expect(player.vm.player.currentItem === item)

            // The next video from the slow server starts on the other one.
            let next = try answer()
            next.sabr?.move(to: first)
            await player.api.answerSABR(.iOSGoogleApp, with: .success(next))
            await play(player, PlaybackFixtures.video("next"))
            #expect(next.sabr?.url == second)
            player.vm.close()
        }
    }
}
