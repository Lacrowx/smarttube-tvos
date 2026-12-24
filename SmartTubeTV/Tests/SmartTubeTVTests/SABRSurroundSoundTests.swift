import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// A SABR picture with another client's surround sound. load() writes the shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("SABR surround sound", .timeLimit(.minutes(1)))
    @MainActor
    struct SABRSurroundSoundTests {
        private let videoId = "sabr-surround"
        private let http = SABRServer()

        nonisolated private static let (h264, aac, eac3) = (
            "video/mp4; codecs=\"avc1.640028\"", "audio/mp4; codecs=\"mp4a.40.2\"", "audio/mp4; codecs=\"ec-3\""
        )
        private static let stereo = SABRStream.format(140, aac)
        private static let picture = SABRStream.format(137, height: 1080, h264)

        private static func surround(url: URL? = nil, language: String? = nil) -> SABRStream.Format {
            SABRStream.Format(
                id: SABRStream.FormatID(itag: 328, lastModified: 1, tags: nil),
                description: VideoFormat(
                    label: "", width: 0, height: 0, fps: 30, mimeType: eac3, url: url,
                    isOriginalAudio: language.map { _ in true }, audioLanguage: language, audioChannels: 6))
        }

        /// The files of `client`'s SABR stream, at an address of its own, with a header each.
        private func answer(
            from client: PlayerClient, _ formats: [SABRStream.Format]
        ) throws -> Result<PlayerInfo, any Error> {
            for format in formats { http.serve(header: try Self.start, of: format) }
            return .success(
                PlayerInfo(
                    video: Video(id: videoId, title: "\(client)", channelTitle: ""),
                    sabr: .scripted(formats, at: try address(of: client)), captionTracks: [], trackingURLs: nil,
                    endCards: []))
        }

        private static var start: Data { get throws { try ScriptedMedia.data("indexed.m4a").prefix(764) } }
        private func address(of client: PlayerClient) throws -> URL { try ScriptedMedia.remote("\(client)") }
        private static var file: URL { get throws { try ScriptedMedia.remote("ec-3.m4a") } }

        /// A player on a surround output for which only SABR plays: a picture with stereo sound from the first client.
        /// - Parameter surround: what the client for the surround sound answers; without, that the video is unavailable.
        private func player(
            surround: [SABRStream.Format]?, items: [ScriptedItemStatuses.Outcome] = [.ready], channels: Int = 6,
            passing: Set<Duration> = [PlaybackTuning.itemStatusTimeout]
        ) async throws -> ScriptedPlayer {
            let player = ScriptedPlayer(items: items, passing: passing, audioChannels: channels, http: http)
            await player.api.answer(.iOS, with: .failure(APIError.missingStreamURLs))
            await player.api.answerSABR(
                .iOSGoogleApp,
                with: try answer(from: .iOSGoogleApp, [Self.picture, Self.stereo]))
            if let surround {
                await player.api.answerSABR(.androidGoogleApp, with: try answer(from: .androidGoogleApp, surround))
            }
            return player
        }

        /// Signs in, and has the TV sign-in's answer list the surround sound.
        private func signIn(_ player: ScriptedPlayer) throws {
            let file = try ScriptedMedia.remote("tv-ec-3.m4a")
            http.files.answer(file, status: 206, with: try ScriptedMedia.data("indexed.m4a"))
            let info = try ScriptedMedia.answer(videoId, formats: [ScriptedMedia.surroundAudio(url: file)]).get()
            player.vm.hasAuthToken = true
            player.vm.tvSignIn.formatsForTesting = { _ in info }
        }

        private func play(_ player: ScriptedPlayer) async {
            player.vm.load(video: PlaybackFixtures.video(videoId))
            await player.vm.session.loadTask?.value
            await waitUntil { !player.vm.isLoading }
        }

        private func expect(
            _ sound: SurroundSoundSource?, in player: ScriptedPlayer, sourceLocation: SourceLocation = #_sourceLocation
        ) {
            let vm = player.vm
            #expect(
                vm.route?.stream == .sabr(.iOSGoogleApp, surroundSound: sound), sourceLocation: sourceLocation)
            #expect(
                vm.session.stream?.audio?.audioChannels == (sound == nil ? nil : 6), sourceLocation: sourceLocation)
            #expect(vm.error == nil, sourceLocation: sourceLocation)
        }

        @Test("The picture plays with the other client's surround sound, and the playlist names its channels")
        func surround() async throws {
            let player = try await player(surround: [Self.stereo, Self.surround()])
            await play(player)
            expect(.androidGoogleApp, in: player)
            let asset = try #require(player.vm.player.currentItem?.asset as? AVURLAsset)
            let (data, _) = try await URLSession.shared.data(from: asset.url)
            let playlist = String(bytes: data, encoding: .utf8) ?? ""
            #expect(playlist.contains("CHANNELS=\"6\""))
            #expect(playlist.contains("CODECS=\"avc1.640028,ec-3\""))
            player.vm.close()
        }

        @Test("Stereo because of a block asks for a sign-in; an unavailable video doesn't", arguments: [true, false])
        func blockedSurround(isBlock: Bool) async throws {
            let player = try await player(surround: nil)
            if isBlock {
                await player.api.answerSABR(.androidGoogleApp, with: .failure(APIError.ipBlocked("blocked")))
            }
            await play(player)
            expect(nil, in: player)
            #expect(player.vm.signInReason == (isBlock ? .fullQuality : nil))
            player.vm.close()
        }

        @Test("Surround sound isn't looked for when it can't play", arguments: [(2, true), (6, false)])
        func notAsked(channels: Int, setting: Bool) async throws {
            let player = try await player(surround: [Self.surround()], channels: channels)
            player.vm.settings.surroundSound = setting
            await play(player)
            expect(nil, in: player)
            #expect(await player.api.sabrRequests == [.iOSGoogleApp])
            player.vm.close()
        }

        @Test("A video the first source doesn't have gets the TV sign-in's surround sound, or stereo signed out")
        func unavailable() async throws {
            let signedIn = try await player(surround: nil)
            try signIn(signedIn)
            await play(signedIn)
            expect(.tvSignIn, in: signedIn)
            signedIn.vm.close()

            let signedOut = try await player(surround: nil)
            await play(signedOut)
            expect(nil, in: signedOut)
            signedOut.vm.close()
        }

        @Test("A video known to be in stereo costs no second request")
        func stereoVideo() async throws {
            let player = try await player(surround: [Self.stereo])
            try signIn(player)
            await play(player)
            expect(nil, in: player)
            player.vm.close()
        }

        @Test("Surround sound in another language than the picture's sound isn't played")
        func otherLanguage() async throws {
            let player = try await player(surround: [Self.surround(language: "de")])
            var english = Self.stereo.description
            (english.audioLanguage, english.isOriginalAudio) = ("en", true)
            let formats = [
                SABRStream.format(137, height: 1080, Self.h264),
                SABRStream.Format(id: Self.stereo.id, description: english),
            ]
            await player.api.answerSABR(.iOSGoogleApp, with: try answer(from: .iOSGoogleApp, formats))
            await play(player)
            expect(nil, in: player)
            player.vm.close()
        }

        @Test("Surround sound whose file doesn't come in time leaves the picture its own sound")
        func tooLate() async throws {
            let player = try await player(
                surround: [Self.surround()], passing: [PlaybackTuning.surroundSoundDeadline])
            http.hang(Self.surround())
            await play(player)
            expect(nil, in: player)
            player.vm.close()
        }

        @Test("A stream with surround sound that doesn't start plays again with the picture's own")
        func doesNotStart() async throws {
            let player = try await player(surround: [Self.surround()], items: [.failed, .ready])
            await play(player)
            expect(nil, in: player)
            #expect(await player.api.sabrRequests.filter { $0 != .androidGoogleApp } == [.iOSGoogleApp])
            player.vm.close()
        }

        @Test("A picture that doesn't start in stereo either says nothing against the surround sound")
        func pictureAtFault() async throws {
            let player = try await player(surround: [Self.surround()], items: [.failed, .failed, .ready])
            await player.api.answerSABR(
                .visionOS,
                with: try answer(from: .visionOS, [SABRStream.format(137, height: 1080, Self.h264), Self.stereo]))
            await play(player)
            #expect(player.vm.route?.stream == .sabr(.visionOS, surroundSound: .androidGoogleApp))
            player.vm.close()
        }

        @Test(
            "Surround sound comes from its address when its stream would stop after a minute or lacks a segment",
            arguments: [true, false])
        func byAddress(stopsAfterAMinute: Bool) async throws {
            let player = try await player(surround: [Self.surround(url: try Self.file)])
            if stopsAfterAMinute { http.stopAfterAMinute(try address(of: .androidGoogleApp)) }
            http.files.answer(try Self.file, status: 206, with: try ScriptedMedia.data("indexed.m4a"))
            await play(player)
            expect(.androidGoogleApp, in: player)
            #expect(try await status(ofSegmentIn: .sound, of: player) == 200)
            // The only place left has all the time; one of two makes way for the other.
            let timeout = try #require(http.files.lastTimeout)
            #expect((timeout > 3) == stopsAfterAMinute)
            player.vm.close()
        }

        private enum Track: Int { case picture, sound }

        /// Asks the local server for a segment as AVPlayer does.
        private func status(ofSegmentIn track: Track, of player: ScriptedPlayer) async throws -> Int? {
            let asset = try #require(player.vm.player.currentItem?.asset as? AVURLAsset)
            let segment = asset.url.deletingLastPathComponent().appending(path: "\(track.rawValue)/0.m4s")
            return (try await URLSession.shared.data(from: segment).1 as? HTTPURLResponse)?.statusCode
        }

        /// A segment of `track` doesn't come, which stops the item. AVPlayer asks for segments of its own at times,
        /// so those of the other track have to hang: one that failed later would count as the cause.
        private func fail(_ track: Track, of player: ScriptedPlayer) async throws {
            #expect(try await status(ofSegmentIn: track, of: player) != 200)
            let item = try #require(player.vm.player.currentItem)
            let played = player.statuses.items.count
            player.vm.playingItem = item
            player.vm.recoverFromPlaybackFailure(of: item, error: nil, trigger: "failed to play to end")
            _ = try await player.statuses.item(played + 1)
            await player.vm.session.exhaustiveRetryTask?.value
        }

        @Test("Surround sound that fails mid-play comes from the other source, then gives way; the picture stays")
        func soundFailsMidPlay() async throws {
            http.hangSegments(of: Self.picture)
            let player = try await player(surround: [Self.surround()], items: [.ready, .ready, .ready])
            try signIn(player)
            await play(player)
            expect(.androidGoogleApp, in: player)

            try await fail(.sound, of: player)
            expect(.tvSignIn, in: player)
            http.files.answer(try ScriptedMedia.remote("tv-ec-3.m4a"), status: 410, with: Data())
            try await fail(.sound, of: player)
            expect(nil, in: player)
            player.vm.close()
        }

        @Test("Signed out, surround sound that fails mid-play is asked for anew once")
        func soundFailsMidPlaySignedOut() async throws {
            http.hangSegments(of: Self.picture)
            let player = try await player(surround: [Self.surround()], items: [.ready, .ready, .ready])
            await play(player)
            try await fail(.sound, of: player)
            expect(.androidGoogleApp, in: player)
            try await fail(.sound, of: player)
            expect(nil, in: player)
            player.vm.close()
        }

        @Test("A picture that fails mid-play makes way for the next client's, and the surround sound stays")
        func pictureFailsMidPlay() async throws {
            http.hangSegments(of: Self.surround())
            let player = try await player(surround: [Self.surround()], items: [.ready, .ready])
            await player.api.answerSABR(
                .visionOS,
                with: try answer(from: .visionOS, [SABRStream.format(136, height: 720, Self.h264), Self.stereo]))
            await play(player)
            try await fail(.picture, of: player)
            #expect(player.vm.route?.stream == .sabr(.visionOS, surroundSound: .androidGoogleApp))
            player.vm.close()
        }
    }
}
