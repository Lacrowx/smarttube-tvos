import Foundation
import SmartTubeCore

// MARK: - Playback on a blocked network

/// What the TV sign-in route got for a load's video.
struct TVSignInAnswer {
    /// The Samsung TV client's formats; nil when the request failed.
    let info: PlayerInfo?
}

extension PlaybackViewModel {

    /// After a network block: the Samsung TV client with the TV sign-in, with every format's `n`
    /// solved, for the tvOS UHD paths. Nil when signed out, when no request gets formats or when
    /// the files can't be prepared.
    func adaptivePlayerInfoWithTVSignIn(for load: PlaybackSession) async -> PlayerInfo? {
        if let answer = load.tvSignInAdaptive { return answer.info }
        guard hasAuthToken else { return nil }
        // The request for the video's surround sound is this one, when it got an answer.
        var info: PlayerInfo?
        var failed: TVSignInIdentity?
        switch await load.surroundSoundFetch?.value {
        case .surround(let surroundSound): info = surroundSound
        case .stereo(let identity, let solve):
            info = await solve()
            failed = identity
        case .failed(let identity): failed = identity
        case nil: break
        }
        if info == nil, !Task.isCancelled {
            info = await tvSignIn.info(videoId: load.video.id, without: failed)
        }
        // A cancelled request's nil says nothing about the video.
        if !Task.isCancelled { load.tvSignInAdaptive = TVSignInAnswer(info: info) }
        return info
    }

    /// Testing only: `--uitesting-force-vp9-remux` treats the player request and the VP9
    /// path's VisionOS request as bot-checked and skips AV1, so the blocked-network flow and
    /// the WebM path run on any network.
    static var forcesWebMRemux: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--uitesting-force-vp9-remux")
        #else
        false
        #endif
    }

    /// Testing only: `--uitesting-force-bot-check` treats the same requests as bot-checked
    /// but keeps AV1, so the TV sign-in's AV1 path runs on any network. Also true with
    /// `--uitesting-force-vp9-remux`.
    static var forcesBotCheck: Bool {
        #if DEBUG
        forcesWebMRemux || ProcessInfo.processInfo.arguments.contains("--uitesting-force-bot-check")
        #else
        false
        #endif
    }

}
