@preconcurrency import AVFoundation
import SmartTubeCore

// tvOS-only playback of VP9/AV1 up to 4K, chosen in Settings › Playback › Video Codec.
// Runs before the regular fallback cascade in `PlaybackViewModel+Fallback.swift`.

extension PlaybackViewModel {
    /// The codecs to try for `settings.tvVideoCodec`, skipping ones this device can't decode.
    /// Empty when only the regular H.264 path applies.
    var tvCodecPlaybackOrder: [AppSettings.TVVideoCodec] {
        settings.tvVideoCodec.playbackOrder(
            vp9Supported: environment.decoders.vp9(),
            av1Supported: environment.decoders.av1())
    }

    /// Starts the VisionOS player request for `tryTVPreferredCodecPlayback`, so it runs
    /// alongside the regular request instead of after it. Does nothing when only H.264 applies, or when
    /// the answer is there from asking for a SABR stream.
    func startTVCodecInfoFetch(for load: PlaybackSession) {
        guard load.tvCodecInfoFetch == nil, !tvCodecPlaybackOrder.isEmpty else { return }
        let (api, videoId) = (api, load.video.id)
        load.tvCodecInfoFetch = Task { await Self.visionOSInfo(api: api, videoId: videoId) }
    }

    /// The VisionOS answer for the load's video: the request already running for it, else a new one
    /// that `tryTVPreferredCodecPlayback` then reuses.
    func visionOSInfo(for load: PlaybackSession) async -> Result<PlayerInfo, any Error> {
        if let fetch = load.tvCodecInfoFetch { return await fetch.value }
        let (api, videoId) = (api, load.video.id)
        let task = Task { await Self.visionOSInfo(api: api, videoId: videoId) }
        load.tvCodecInfoFetch = task
        return await task.value
    }

    /// The VisionOS player request, keeping its error: a bot check sends the UHD paths through
    /// the TV sign-in.
    private static func visionOSInfo(
        api: any InnerTubeAPIProtocol, videoId: String
    ) async -> Result<PlayerInfo, any Error> {
        if forcesBotCheck { return .failure(APIError.ipBlocked("simulated for testing")) }
        do {
            return .success(try await api.fetchPlayerInfo(videoId: videoId, client: .visionOS))
        } catch {
            return .failure(error)
        }
    }

    /// Plays the load's video with the codec chosen in `settings.tvVideoCodec` before the regular
    /// path, which tops out at 1080p H.264 on Apple TV. Returns `false` to fall through.
    /// Codecs the device can't decode are skipped: AV1 falls back to VP9, VP9 to the regular path.
    func tryTVPreferredCodecPlayback(for load: PlaybackSession) async -> Bool {
        let choice = settings.tvVideoCodec
        // Through the TV sign-in there is no H.264 HLS stream to fall back to, so AV1 / VP9 are
        // used even when the Video Codec setting is H.264.
        let order =
            load.signedInWithoutHLS && tvCodecPlaybackOrder.isEmpty
            ? AppSettings.TVVideoCodec.av1.playbackOrder(
                vp9Supported: environment.decoders.vp9(),
                av1Supported: environment.decoders.av1())
            : tvCodecPlaybackOrder
        if order.first != choice, choice != .h264 {
            load.logStep(
                "[VisionOS] \(choice.rawValue) not decodable on this device — trying \(order.map(\.rawValue))")
        }
        guard !order.isEmpty else { return false }
        // The regular request was already refused; don't send the VisionOS one too.
        if load.signedInWithoutHLS { return await tryUHDWithTVSignIn(for: load, order: order) }
        // One VisionOS request serves both AV1 and VP9; reuse the one loadAsync started.
        let result = await visionOSInfo(for: load)
        if await trySurroundSound(for: load, beside: try? result.get(), order: order) { return true }
        let info: PlayerInfo
        switch result {
        case .success(let visionOSInfo):
            info = visionOSInfo
        case .failure(APIError.ipBlocked):
            load.blockLosses.refused.insert(.uhdPicture)
            if await tryUHDWithTVSignIn(for: load, order: order) { return true }
            return await tryUHDWithGoogleApp(for: load, order: order)
        case .failure:
            load.logStep("[VisionOS] player request failed — falling back")
            return false
        }
        let plan = StreamPlan(visionOS: info, codecs: order, conditions: planConditions(for: load))
        if await play(plan, for: load) == .plays { return true }
        // For AV1 alone only its files were tried, not the answer's other streams.
        load.visionOSStreamsFailed = order.contains(.vp9)
        return false
    }

    /// Bot check of the VisionOS request only: the Google app's client has the same VP9 HLS stream. One more
    /// request, so only for a video whose picture the regular stream doesn't have.
    private func tryUHDWithGoogleApp(for load: PlaybackSession, order: [AppSettings.TVVideoCodec]) async -> Bool {
        guard load.answerSource == .iOS, order.contains(.vp9), offersUHD(load),
            !load.failures.refusedSources.contains(.iOSGoogleApp)
        else { return false }
        do {
            let info = try await api.fetchPlayerInfo(
                videoId: load.video.id, client: FallbackSource.iOSGoogleApp.profile.client)
            return await playStreams(
                of: info, StreamAttempt(.iOSGoogleApp, .firstChoice), progressive: false, for: load) == .plays
        } catch {
            load.logStep("[iOSGoogleApp] player request failed: \(error)")
            return false
        }
    }

    /// Bot check: the VisionOS request is refused, so there is no VP9 HLS stream. The TV
    /// sign-in's adaptive formats have AV1 (played from MP4 byte ranges), used for the VP9 setting
    /// too when the device decodes AV1, and VP9 as WebM, which `TrackServer` rewraps.
    private func tryUHDWithTVSignIn(for load: PlaybackSession, order: [AppSettings.TVVideoCodec]) async -> Bool {
        guard !order.isEmpty else { return false }
        guard let signedInInfo = await adaptivePlayerInfoWithTVSignIn(for: load) else {
            load.logStep("[VisionOS] blocked and no TV sign-in formats — falling back")
            return false
        }
        return await play(
            StreamPlan(signedIn: signedInInfo, codecs: order, conditions: planConditions(for: load)), for: load)
            == .plays
    }
}
