import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// When the player asks for a sign-in: only once a block costs the video, or its best picture or sound, and no
// route keeps both. load() writes the shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("Asking for a sign-in", .timeLimit(.minutes(1)))
    @MainActor
    struct SignInReasonTests {
        private let videoId = "sign-in"
        private let blocked = Result<PlayerInfo, any Error>.failure(APIError.ipBlocked("blocked"))

        /// A signed-out player whose regular stream plays up to 1080p, with YouTube refusing the VP9 one.
        private func player(
            height: Int = 2160, codec: AppSettings.TVVideoCodec = .vp9, channels: Int = 2
        ) async throws -> ScriptedPlayer {
            let player = ScriptedPlayer(items: [.ready, .ready], decoding: [.vp9], audioChannels: channels)
            player.vm.settings.tvVideoCodec = codec
            let file = try ScriptedMedia.remote("file.mp4")
            await player.api.answer(
                .iOS, for: videoId,
                with: ScriptedMedia.answer(
                    videoId, formats: [ScriptedMedia.h264(height, url: file)],
                    hls: try ScriptedMedia.copy("video.mp4")))
            await player.api.answer(.visionOS, for: videoId, with: blocked)
            return player
        }

        private func play(_ player: ScriptedPlayer) async {
            player.vm.load(video: PlaybackFixtures.video(videoId))
            await player.vm.session.loadTask?.value
            await waitUntil { !player.vm.isLoading }
        }

        @Test(
            "A block that leaves nothing to play asks for a sign-in; another error doesn't", arguments: [true, false])
        func nothingPlays(isBlock: Bool) async {
            let player = ScriptedPlayer(items: [])
            await player.api.answer(
                .iOS, for: videoId, with: isBlock ? blocked : .failure(APIError.unavailable("private")))
            await play(player)
            await waitUntil { player.vm.error != nil }
            #expect(player.vm.signInReason == (isBlock ? .toPlay : nil))
            player.vm.close()
        }

        @Test("A sign-in is asked for again only when YouTube refuses the one there is", arguments: [true, false])
        func signedIn(isRefused: Bool) async {
            let player = ScriptedPlayer(items: [])
            let vm = player.vm
            await player.api.answer(.iOS, for: videoId, with: blocked)
            vm.hasAuthToken = true
            vm.tvSignInFormatsForTesting = { _ in
                vm.signInWasRefused = isRefused
                return nil
            }
            await play(player)
            #expect(vm.signInReason == (isRefused ? .toPlay : nil))
            vm.close()
        }

        @Test("Playing in 1080p because of a block asks for a sign-in")
        func pictureLost() async throws {
            let player = try await player()
            await play(player)
            #expect(player.vm.route?.description == "primaryHLS")
            #expect(player.vm.signInReason == .fullQuality)
            player.vm.close()
        }

        /// Why 1080p is all there is to play, block or not.
        enum NoLoss: CaseIterable, Sendable { case video, codecSetting, qualitySetting }

        @Test("1080p that isn't the block's doing asks for nothing", arguments: NoLoss.allCases)
        func nothingLost(_ reason: NoLoss) async throws {
            let player = try await player(
                height: reason == .video ? 1080 : 2160, codec: reason == .codecSetting ? .h264 : .vp9)
            if reason == .qualitySetting { player.vm.settings.preferredQuality = .q1080 }
            await play(player)
            #expect(player.vm.route != nil)
            #expect(player.vm.signInReason == nil)
            player.vm.close()
        }

        @Test("Another source with the full picture plays, and nothing is asked for")
        func anotherSourceKeepsThePicture() async throws {
            let player = try await player()
            await player.api.answer(
                .iOSGoogleApp, for: videoId,
                with: ScriptedMedia.answer(videoId, hls: try ScriptedMedia.remote("google.m3u8")))
            await play(player)
            #expect(player.vm.route?.description == "iOSGoogleApp/HLS")
            #expect(player.vm.signInReason == nil)
            player.vm.close()
        }

        @Test("A source asked before the block was known still plays the video")
        func answerFromBeforeTheBlock() async throws {
            let player = try await player()
            await player.api.answer(.iOS, for: videoId, with: blocked)
            await player.api.answer(
                .visionOS, for: videoId,
                with: ScriptedMedia.answer(videoId, hls: try ScriptedMedia.remote("visionos.m3u8")))
            await play(player)
            #expect(player.vm.route?.description == "VisionOS/HLS")
            #expect(player.vm.signInReason == nil)
            player.vm.close()
        }

        @Test("After the sign-in the video plays at once, where it was, with the new sign-in")
        func playsAgain() async throws {
            let player = try await player()
            let vm = player.vm
            await play(player)
            player.stopTimeUpdates()
            vm.currentTime = 70
            vm.suspend()
            await player.api.answer(
                .visionOS, for: videoId,
                with: ScriptedMedia.answer(videoId, hls: try ScriptedMedia.remote("visionos.m3u8")))

            await vm.playAgain(signedInWith: "new")
            #expect(vm.session.savedPositionToRestore == 70)
            await vm.session.loadTask?.value
            await waitUntil { !vm.isLoading }

            #expect(vm.hasAuthToken)
            #expect(await player.api.authTokens.last == "new")
            #expect(vm.route?.description == "VisionOS/HLS")
            #expect(vm.isPlaying)
            #expect(vm.signInReason == nil)
            vm.close()
        }
    }
}

@Suite("Sign-ins the player may ask for")
@MainActor
struct SignInOffersTests {
    @Test("A no to full quality holds for a day; a video that doesn't play is asked about every time")
    func declined() {
        let offers = SignInOffers()
        let now = Date()
        #expect(offers.allows(.fullQuality, now: now))
        offers.declined(.toPlay, now: now)
        #expect(offers.allows(.fullQuality, now: now) && offers.allows(.toPlay, now: now))
        offers.declined(.fullQuality, now: now)
        #expect(!offers.allows(.fullQuality, now: now.addingTimeInterval(23 * 3600)))
        #expect(offers.allows(.toPlay, now: now))
        #expect(offers.allows(.fullQuality, now: now.addingTimeInterval(24 * 3600)))
    }

    @Test("Only YouTube's own no refuses a sign-in, not a failed request")
    func refusals() {
        for error in [APIError.ipBlocked(""), .signInRequired, .notAuthenticated, .httpError(401), .httpError(403)] {
            #expect(PlaybackViewModel.refusesSignIn(error))
        }
        #expect(!PlaybackViewModel.refusesSignIn(APIError.httpError(500)))
        #expect(!PlaybackViewModel.refusesSignIn(URLError(.timedOut)))
    }
}
