import AVFoundation
import SmartTubeCore

/// A client's AV1 files, up to 2160p. Every HLS manifest YouTube serves without VP9 tops out at
/// 1080p H.264, but the adaptive files include AV1 above that. AVURLAsset opens those fragmented
/// MP4 files slowly and the CDN throttles requests over ~10 MB, so `TrackServer` makes an HLS stream
/// of their `sidx` indexes, whose byte ranges AVPlayer loads itself where it can, with every height
/// as a variant for ABR.
struct AV1Route: StreamRoute {
    let route: PlaybackRoute
    let info: PlayerInfo
    private let ladder: [VideoFormat]
    private let audio: VideoFormat
    /// A height another stream has too isn't worth this one.
    private let minimumHeight: Int

    /// Nil when the answer has no such files above `conditions.minimumUHDHeight`.
    /// - Parameter tvSignIn: why the answer is the TV sign-in's; nil for VisionOS's.
    init?(_ info: PlayerInfo, tvSignIn: PlaybackRoute.TVSignInUse?, conditions: StreamPlan.Conditions) {
        let minimumHeight = conditions.minimumUHDHeight
        // HDR videos only have 10-bit PQ AV1; those count only when the display can show HDR.
        let ladder = info.av1VideoLadder(maximumHeight: conditions.maximumHeight, allowsHDR: conditions.allowsHDR)
        guard ladder.contains(where: { $0.nominalHeight >= minimumHeight }), let audio = conditions.audio(of: info)
        else { return nil }
        route = PlaybackRoute(.av1(tvSignIn: tvSignIn))
        self.info = info
        self.ladder = ladder
        self.audio = audio
        self.minimumHeight = minimumHeight
    }

    func prepare(for load: PlaybackSession, in context: RouteContext) async throws -> PreparedStream {
        var videoFiles: [(VideoFormat, StreamFile)] = []
        for format in ladder { if let file = await file(of: format, in: context) { videoFiles.append((format, file)) } }
        let audioFile = await file(of: audio, in: context)
        async let anyAudioTrack = audioFile?.mp4Track(of: audio)
        let video = await Self.videoTracks(of: videoFiles)
        guard let audioTrack = await anyAudioTrack else { throw StreamUnavailable("audio index unavailable") }
        guard video.contains(where: { $0.format.nominalHeight >= minimumHeight }) else {
            throw StreamUnavailable("UHD index unavailable")
        }
        load.logStep(
            "[\(route)] tracks=\(video.map { "\($0.height)p \($0.track.codecs)" }) audio=\(audioTrack.codecs)")
        // The playlist starts at the resume position (EXT-X-START).
        let server = TrackServer(
            video: video, audio: TrackServer.Audio(audioTrack, channels: audio.audioChannels),
            previews: await previews(in: context), startSeconds: load.savedPositionToRestore,
            loadsOverIPv4: videoFiles.first?.1.overIPv4 == true)
        guard let item = await server.startItem() else { throw StreamUnavailable("server could not start") }
        return PreparedStream(
            item: item, route: route, info: info, url: ladder.first?.url, formats: video.map(\.format), audio: audio,
            helper: server, startsAtResumePosition: true)
    }

    /// The file as its index is read: from its own server, which is known to have it.
    private func file(of format: VideoFormat, in context: RouteContext) async -> StreamFile? {
        guard let url = format.url else { return nil }
        return StreamFile(
            url: url, userAgent: InnerTubeClients.VisionOS.userAgent, http: context.environment.http,
            overIPv4: await context.api.playsOnlyOverIPv4(url), deadline: PlaybackTuning.indexDeadline,
            reroutes: false)
    }

    /// The tracks of the files whose index could be read, the highest first.
    private static func videoTracks(of files: [(VideoFormat, StreamFile)]) async -> [VideoTrack] {
        await withTaskGroup(of: VideoTrack?.self) { group in
            for (format, file) in files { group.addTask { await file.mp4VideoTrack(of: format) } }
            var tracks: [VideoTrack] = []
            for await case let track? in group { tracks.append(track) }
            return tracks.sorted { $0.height > $1.height }
        }
    }

    private func previews(in context: RouteContext) async -> TrackServer.Previews? {
        guard let format = ScrubPreviews.source(among: info.formats), let file = await file(of: format, in: context)
        else { return nil }
        return TrackServer.Previews(
            format: format, track: LateTrack { await file.mp4Track(of: format, throughTheApp: true) })
    }
}
