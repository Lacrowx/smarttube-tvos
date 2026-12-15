@preconcurrency import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// tvOS-only playback of VP9/AV1 up to 4K, chosen in Settings › Playback › Video Codec.
// Runs before the regular fallback cascade in `PlaybackViewModel+Fallback.swift`.

extension PlaybackViewModel {
    /// The codecs to try for `settings.tvVideoCodec`, skipping ones this device can't decode.
    /// Empty when only the regular H.264 path applies.
    private var tvCodecPlaybackOrder: [AppSettings.TVVideoCodec] {
        settings.tvVideoCodec.playbackOrder(
            vp9Supported: HLSPlaybackPolicy.vp9DecoderAvailable,
            av1Supported: HLSPlaybackPolicy.av1DecoderAvailable)
    }

    /// Starts the VisionOS player request for `tryTVPreferredCodecPlayback`, so it runs
    /// alongside the regular request instead of after it. Does nothing when only H.264 applies.
    func startTVCodecInfoFetch(videoId: String) {
        session.tvCodecInfoFetch?.task.cancel()
        session.tvCodecInfoFetch = nil
        guard !tvCodecPlaybackOrder.isEmpty else { return }
        let api = self.api
        session.tvCodecInfoFetch = (videoId, Task { await Self.visionOSInfo(api: api, videoId: videoId) })
    }

    /// The VisionOS answer for `videoId`: the request already running for it, else a new one
    /// that `tryTVPreferredCodecPlayback` then reuses.
    func visionOSInfo(videoId: String) async -> Result<PlayerInfo, any Error> {
        if let fetch = session.tvCodecInfoFetch, fetch.videoId == videoId { return await fetch.task.value }
        let api = self.api
        let task = Task { await Self.visionOSInfo(api: api, videoId: videoId) }
        session.tvCodecInfoFetch = (videoId, task)
        return await task.value
    }

    /// Drops the VisionOS answer (or request) kept for this video, so the next use asks again.
    func forgetVisionOSAnswer() {
        session.tvCodecInfoFetch?.task.cancel()
        session.tvCodecInfoFetch = nil
    }

    /// The VisionOS player request, keeping its error: a bot check sends the UHD paths through
    /// the TV sign-in.
    private static func visionOSInfo(
        api: any InnerTubeAPIProtocol, videoId: String
    ) async -> Result<PlayerInfo, any Error> {
        do {
            return .success(try await api.fetchPlayerInfoVisionOS(videoId: videoId))
        } catch {
            return .failure(error)
        }
    }

    /// Plays `video` with the codec chosen in `settings.tvVideoCodec` before the regular
    /// path, which tops out at 1080p H.264 on Apple TV. Returns `false` to fall through.
    /// Codecs the device can't decode are skipped: AV1 falls back to VP9, VP9 to the regular path.
    func tryTVPreferredCodecPlayback(video: Video) async -> Bool {
        let choice = settings.tvVideoCodec
        // Through the TV sign-in there is no H.264 HLS stream to fall back to, so AV1 / VP9 are
        // used even when the Video Codec setting is H.264.
        let order =
            session.blockedWithoutHLS && tvCodecPlaybackOrder.isEmpty
            ? AppSettings.TVVideoCodec.av1.playbackOrder(
                vp9Supported: HLSPlaybackPolicy.vp9DecoderAvailable,
                av1Supported: HLSPlaybackPolicy.av1DecoderAvailable)
            : tvCodecPlaybackOrder
        if order.first != choice, choice != .h264 {
            playerLog.notice(
                "[VisionOS] \(choice.rawValue) not decodable on this device — trying \(order.map(\.rawValue))")
        }
        guard !order.isEmpty else { return false }
        // The regular request was already refused; don't send the VisionOS one too.
        if session.blockedWithoutHLS { return await tryUHDWithTVSignIn(video: video, order: order) }
        // One VisionOS request serves both AV1 and VP9; reuse the one loadAsync started.
        let result: Result<PlayerInfo, any Error>
        if Self.forcesBotCheck {
            result = .failure(APIError.ipBlocked("simulated for testing"))
        } else {
            result = await visionOSInfo(videoId: video.id)
        }
        let info: PlayerInfo
        switch result {
        case .success(let visionOSInfo):
            info = visionOSInfo
        case .failure(APIError.ipBlocked):
            return await tryUHDWithTVSignIn(video: video, order: order)
        case .failure:
            playerLog.notice("[VisionOS] player request failed — falling back")
            return false
        }
        for codec in order {
            switch codec {
            case .av1:
                if await tryAV1UHDPlayback(video: video, info: info) { return true }
            case .vp9:
                if await tryVP9UHDPlayback(video: video, info: info) { return true }
            case .h264:
                break
            }
        }
        return false
    }

    /// Bot check: the VisionOS request is refused, so there is no VP9 HLS stream. The TV
    /// sign-in's adaptive formats have AV1 (played from MP4 byte ranges), used for the VP9 setting
    /// too when the device decodes AV1, and VP9 as WebM, which `WebMRemuxServer` rewraps.
    private func tryUHDWithTVSignIn(video: Video, order: [AppSettings.TVVideoCodec]) async -> Bool {
        guard !order.isEmpty else { return false }
        guard let signedInInfo = await adaptivePlayerInfoWithTVSignIn(videoId: video.id) else {
            playerLog.notice("[VisionOS] blocked and no TV sign-in formats — falling back")
            return false
        }
        if HLSPlaybackPolicy.av1DecoderAvailable, !Self.forcesWebMRemux,
            await tryAV1UHDPlayback(video: video, info: signedInInfo, whileBlocked: true)
        {
            return true
        }
        if order.contains(.vp9), await tryWebMRemuxPlayback(video: video, info: signedInInfo) { return true }
        playerLog.notice("[VisionOS] blocked — falling back")
        return false
    }

    /// VP9: YouTube's VisionOS HLS stream; attemptURL's HLS policy keeps its VP9 variants
    /// whenever the Video Codec choice is not H.264 and the VP9 decoder is available.
    private func tryVP9UHDPlayback(video: Video, info: PlayerInfo) async -> Bool {
        if await tryAllStreams(
            video: video, info: info, attempt: StreamAttempt(.visionOS, .firstChoice), skipMuxed: true)
        {
            return true
        }
        playerLog.notice("[VisionOS/VP9] failed — falling back")
        return false
    }

    /// AV1 choice of `settings.tvVideoCodec`. On Apple TVs without VP9 every HLS
    /// manifest YouTube serves tops out at 1080p H.264, but the VisionOS client's adaptive
    /// formats include AV1 up to 2160p. AVURLAsset opens those fragmented-MP4 files slowly
    /// and the CDN throttles requests over ~10 MB, so instead each file's `sidx` index is
    /// turned into an HLS playlist of byte ranges (`DASHToHLS`) that AVPlayer plays natively,
    /// with every AV1 height as a variant for ABR. Returns `false` to fall back to VP9 or the
    /// regular path.
    private func tryAV1UHDPlayback(video: Video, info: PlayerInfo, whileBlocked: Bool = false) async -> Bool {
        let cap = effectiveQuality.maxHeight
        // HDR videos only have 10-bit PQ AV1; keep those only when the display can show HDR.
        let hdrOK = AVPlayer.eligibleForHDRPlayback
        let ladder = info.av1VideoLadder(maximumHeight: cap, allowsHDR: hdrOK)
        guard session.blockedWithoutHLS || ladder.contains(where: { $0.nominalHeight > 1080 }), !ladder.isEmpty,
            let audioURL = info.bestAdaptiveAudioURL,
            let audio = info.formats.first(where: { $0.url == audioURL }),
            let audioCodec = DASHToHLS.codecs(fromMimeType: audio.mimeType)
        else {
            playerLog.notice("[VisionOS/AV1] no AV1 above 1080p for \(video.id) — falling back")
            return false
        }

        // Fetch each file's init + sidx (first 256 KB) in parallel.
        let previewFormat = ScrubPreviews.source(among: info.formats)
        let urls = ladder.compactMap(\.url) + [audioURL] + [previewFormat?.url].compactMap(\.self)
        let indexes = await withTaskGroup(of: (URL, DASHSegmentIndex?).self) { group in
            for url in urls {
                group.addTask { (url, await Self.fetchDASHIndex(url)) }
            }
            var result: [URL: DASHSegmentIndex] = [:]
            for await (url, index) in group { result[url] = index }
            return result
        }
        guard let audioIndex = indexes[audioURL] else {
            playerLog.notice("[VisionOS/AV1] audio index unavailable — falling back")
            return false
        }
        var playlists = await Self.av1MediaPlaylists(
            ladder: ladder, audioURL: audioURL, audioIndex: audioIndex, previewFormat: previewFormat,
            indexes: indexes)
        let indexedUHD = ladder.contains { format in
            (session.blockedWithoutHLS || format.nominalHeight > 1080) && format.url.map { indexes[$0] != nil } == true
        }
        guard indexedUHD else {
            playerLog.notice("[VisionOS/AV1] UHD index unavailable — falling back")
            return false
        }
        playlists.texts["master.m3u8"] = DASHToHLS.multivariantPlaylist(
            variants: playlists.variants, audioURI: "audio.m3u8", audioCodec: audioCodec,
            audioPeakBitrate: audioIndex.peakBitrate, audioAverageBitrate: audioIndex.averageBitrate,
            previews: playlists.previews)
        playerLog.notice(
            "[VisionOS/AV1] DASH→HLS variants=\(playlists.variants.map { "\($0.height)p \($0.videoRange)" }) hdrDisplay=\(hdrOK) audio=\(audio.mimeType) previews=\(playlists.previews != nil)"
        )

        let loader = InMemoryPlaylistLoader(playlists: playlists.texts)
        guard let asset = loader.makeAsset(multivariantName: "master.m3u8") else { return false }
        // The index fetches above may outlast this video's load.
        guard isCurrentLoad(video) else { return false }
        playerInfo = info
        availableCaptions = info.captionTracks
        autoApplyCaptionPreference(tracks: info.captionTracks)
        session.lastAttemptedStreamURL = ladder.first?.url
        // The loader is kept only once its item is the player's: a swap that aborts must leave
        // the current item with its own loader.
        let item = AVPlayerItem(asset: asset)
        if await playPreparedItem(
            item, for: video, info: info, route: PlaybackRoute(.av1(blocked: whileBlocked)))
        {
            av1PlaylistLoader = loader
            // Quality menu = the AV1 variants in the playlist; picking one caps this item's
            // ABR in place (`PlaybackQualityManager.selectFormat(_:inPlace:)`).
            availableFormats = ladder.filter { format in playlists.variants.contains { $0.height == format.height } }
            return true
        }
        if player.currentItem === item { av1PlaylistLoader = nil }
        playerLog.notice("[VisionOS/AV1] failed — falling back")
        return false
    }

    private struct AV1Playlists: Sendable {
        /// By name, as the variants refer to them.
        var texts: [String: String]
        var variants: [DASHToHLS.Variant] = []
        var previews: DASHToHLS.Variant?
    }

    /// The media playlists over the byte ranges of the audio file (`audio.m3u8`), of each
    /// indexed AV1 file (`video<height>.m3u8`) and of the scrub previews' file
    /// (`previews.m3u8`), with the variant entry of each video one. Built
    /// off the main actor: every file has a line per fragment, each with its long signed URL.
    @concurrent
    nonisolated private static func av1MediaPlaylists(
        ladder: [VideoFormat], audioURL: URL, audioIndex: DASHSegmentIndex, previewFormat: VideoFormat?,
        indexes: [URL: DASHSegmentIndex]
    ) async -> AV1Playlists {
        var playlists = AV1Playlists(texts: [
            "audio.m3u8": DASHToHLS.mediaPlaylist(url: StreamHosts.shared.reroute(audioURL), index: audioIndex)
        ])
        for format in ladder {
            let name = "video\(format.height).m3u8"
            guard let url = format.url, let index = indexes[url],
                let variant = variant(of: format, index: index, uri: name)
            else { continue }
            playlists.texts[name] = DASHToHLS.mediaPlaylist(url: StreamHosts.shared.reroute(url), index: index)
            playlists.variants.append(variant)
        }
        if let previewFormat, let url = previewFormat.url, let index = indexes[url] {
            playlists.previews = variant(of: previewFormat, index: index, uri: "previews.m3u8")
            playlists.texts["previews.m3u8"] = ScrubPreviews.keyframePlaylist(
                url: StreamHosts.shared.reroute(url), index: index, scheme: InMemoryPlaylistLoader.scheme)
        }
        return playlists
    }

    nonisolated private static func variant(
        of format: VideoFormat, index: DASHSegmentIndex, uri: String
    ) -> DASHToHLS.Variant? {
        guard let codecs = DASHToHLS.codecs(fromMimeType: format.mimeType) else { return nil }
        return DASHToHLS.Variant(
            uri: uri, codecs: codecs,
            width: format.width > 0 ? format.width : format.height * 16 / 9, height: format.height,
            frameRate: format.fps, peakBitrate: index.peakBitrate, averageBitrate: index.averageBitrate)
    }

    /// Reads the init section and `sidx` index from the start of a DASH file.
    nonisolated private static func fetchDASHIndex(_ url: URL) async -> DASHSegmentIndex? {
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue(InnerTubeClients.VisionOS.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=0-262143", forHTTPHeaderField: "Range")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
            let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode)
        else { return nil }
        return DASHSegmentIndex.parse(data)
    }
}
