@preconcurrency import AVFoundation
import SmartTubeCore

// Playback of VP9 and AV1 up to 4K, where the device decodes them.
// Runs before the regular fallback cascade in `PlaybackViewModel+Fallback.swift`.

extension PlaybackViewModel {
    /// Starts the VisionOS player request for `tryTVPreferredCodecPlayback`, so it runs
    /// alongside the regular request instead of after it. Does nothing when only H.264 applies, or when
    /// the answer is there from asking for a SABR stream.
    func startTVCodecInfoFetch(for load: PlaybackSession) {
        guard load.tvCodecInfoFetch == nil, !environment.codecs.isEmpty else { return }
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

    /// Plays the load's video in AV1 or VP9 before the regular path, which tops out at 1080p H.264
    /// on Apple TV. Returns `false` to fall through, at once when the device decodes neither.
    func tryTVPreferredCodecPlayback(for load: PlaybackSession) async -> Bool {
        let codecs = environment.codecs
        guard !codecs.isEmpty else { return false }
        // The regular request was already refused; don't send the VisionOS one too.
        if load.signedInWithoutHLS { return await tryUHDWithTVSignIn(for: load) }
        // One VisionOS request serves both AV1 and VP9; reuse the one loadAsync started.
        let result = await visionOSInfo(for: load)
        if await trySurroundSound(for: load, beside: try? result.get()) { return true }
        let info: PlayerInfo
        switch result {
        case .success(let visionOSInfo):
            info = visionOSInfo
        case .failure(APIError.ipBlocked):
            load.blockLosses.refused.insert(.uhdPicture)
            if await tryUHDWithTVSignIn(for: load) { return true }
            return await tryUHDWithGoogleApp(for: load)
        case .failure:
            load.logStep("[VisionOS] player request failed — falling back")
            return false
        }
        let plan = StreamPlan(visionOS: info, conditions: planConditions(for: load))
        if await play(plan, for: load) == .plays { return true }
        // For AV1 alone only its files were tried, not the answer's other streams.
        load.visionOSStreamsFailed = codecs.contains(.vp9)
        return false
    }

    /// Bot check of the VisionOS request only: the Google app's client has the same VP9 HLS stream. One more
    /// request, so only for a video whose picture the regular stream doesn't have.
    private func tryUHDWithGoogleApp(for load: PlaybackSession) async -> Bool {
        guard load.answerSource == .iOS, environment.codecs.contains(.vp9), offersUHD(load),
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
    /// sign-in's adaptive formats have AV1 (played from MP4 byte ranges) and VP9 as WebM, which
    /// `TrackServer` rewraps.
    private func tryUHDWithTVSignIn(for load: PlaybackSession) async -> Bool {
        guard let signedInInfo = await adaptivePlayerInfoWithTVSignIn(for: load) else {
            load.logStep("[VisionOS] blocked and no TV sign-in formats — falling back")
            return false
        }
        return await play(StreamPlan(signedIn: signedInInfo, conditions: planConditions(for: load)), for: load)
            == .plays
    }
}
