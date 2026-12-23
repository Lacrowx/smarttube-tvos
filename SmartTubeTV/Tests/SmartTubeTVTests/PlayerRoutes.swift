import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

/// The six ways a video gets into the player, each with the answers that lead `load()` to it.
enum PlayerRoute: CaseIterable, Sendable {
    /// The load's own HLS stream.
    case regular
    /// Another client's HLS stream, after an iOS answer without stream URLs.
    case clientHLS
    /// Separate video and audio files, composed.
    case composition
    case av1
    /// VP9 WebM files through the local server, after a network block.
    case webM
    case audioOnly

    var codecs: [AppSettings.TVVideoCodec] {
        switch self {
        case .av1: [.av1]
        case .webM: [.vp9]
        default: []
        }
    }

    /// The route's label while it plays.
    var label: String {
        switch self {
        case .regular, .audioOnly: "primaryHLS"
        case .clientHLS: "VisionOS[1]/HLS"
        case .composition: "iOS"
        case .av1: "VisionOS/AV1"
        case .webM: "TVSignIn/VP9"
        }
    }

    /// How many items the route needs: audio-only goes over the video's own.
    var itemCount: Int { self == .audioOnly ? 2 : 1 }

    @MainActor
    func prepare(_ player: ScriptedPlayer, videoId: String) async throws {
        let api = player.api
        // A file that really plays: AVPlayer doesn't take back an item that failed for real.
        let regular = try ScriptedMedia.copy("video.mp4")
        switch self {
        case .regular:
            await api.answer(.iOS, for: videoId, with: ScriptedMedia.answer(videoId, hls: regular))
        case .clientHLS:
            await api.answer(.iOS, for: videoId, with: .failure(APIError.missingStreamURLs))
            await api.answer(
                .visionOS, for: videoId,
                with: ScriptedMedia.answer(videoId, hls: try ScriptedMedia.remote("visionos.m3u8")))
        case .composition:
            await api.answer(
                .iOS, for: videoId,
                with: ScriptedMedia.answer(
                    videoId,
                    formats: [
                        ScriptedMedia.h264(1080, url: try ScriptedMedia.copy("video.mp4")),
                        ScriptedMedia.audio(url: try ScriptedMedia.copy("audio.m4a")),
                    ]))
        case .av1:
            let video = try ScriptedMedia.remote("av1-2160.mp4")
            let audio = try ScriptedMedia.remote("audio.m4a")
            let index = try ScriptedMedia.data("indexed.m4a")
            player.http.answer(video, status: 206, with: index)
            player.http.answer(audio, status: 206, with: index)
            await api.answer(.iOS, for: videoId, with: ScriptedMedia.answer(videoId, hls: regular))
            await api.answer(
                .visionOS, for: videoId,
                with: ScriptedMedia.answer(
                    videoId,
                    formats: [
                        ScriptedMedia.video(2160, codec: "video/mp4; codecs=\"av01.0.12M.08\"", url: video),
                        ScriptedMedia.audio(url: audio),
                    ]))
        case .webM:
            let video = try ScriptedMedia.remote("vp9-2160.webm")
            let audio = try ScriptedMedia.remote("audio.m4a")
            player.http.answer(video, status: 206, with: try ScriptedMedia.data("video.webm"))
            player.http.answer(audio, status: 206, with: try ScriptedMedia.data("indexed.m4a"))
            let formats = [
                ScriptedMedia.video(2160, codec: "video/webm; codecs=\"vp9\"", url: video),
                ScriptedMedia.audio(url: audio),
            ]
            await api.answer(.iOS, for: videoId, with: .failure(APIError.ipBlocked("blocked")))
            await api.answer(.visionOS, for: videoId, with: .failure(APIError.ipBlocked("blocked")))
            await api.answer(.tvSignIn, for: videoId, with: ScriptedMedia.answer(videoId, formats: formats))
            player.vm.hasAuthToken = true
            player.vm.tvSignIn.formatsForTesting = { id in
                try? await api.fetchPlayerInfo(videoId: id, client: .tvSamsung(signatureTimestamp: 0))
            }
        case .audioOnly:
            await api.answer(
                .iOS, for: videoId,
                with: ScriptedMedia.answer(
                    videoId, formats: [ScriptedMedia.audio(url: try ScriptedMedia.copy("audio.m4a"))], hls: regular))
            player.vm.isAudioOnlyMode = true
        }
    }
}
