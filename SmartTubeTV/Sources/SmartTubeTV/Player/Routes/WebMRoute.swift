import AVFoundation
import SmartTubeCore

/// VP9 as WebM files, which `TrackServer` rewraps on this device: after a network block the TV
/// sign-in's answer has no HLS stream.
struct WebMRoute: StreamRoute {
    let route: PlaybackRoute
    let info: PlayerInfo
    private let hdr: Bool
    private let ladder: [VideoFormat]
    private let audio: VideoFormat

    /// Nil when the answer has no such files above `conditions.minimumUHDHeight`.
    /// - Parameters:
    ///   - hdr: plays the HDR files (`vp9.2`) instead of the SDR ones.
    ///   - tvSignIn: why the answer is the TV sign-in's.
    init?(_ info: PlayerInfo, hdr: Bool, tvSignIn: PlaybackRoute.TVSignInUse, conditions: StreamPlan.Conditions) {
        let ladder = info.vp9VideoLadder(hdr: hdr, maximumHeight: conditions.maximumHeight)
        // The audio rendition is played from MP4 byte ranges (DASHToHLS reads MP4 indexes only).
        guard ladder.contains(where: { $0.nominalHeight >= conditions.minimumUHDHeight }),
            let audio = conditions.audio(of: info)
        else { return nil }
        route = PlaybackRoute(.webM(hdr: hdr, tvSignIn: tvSignIn))
        self.info = info
        self.hdr = hdr
        self.ladder = ladder
        self.audio = audio
    }

    func prepare(for load: PlaybackSession, in context: RouteContext) async throws -> PreparedStream {
        var overIPv4 = false
        if let video = ladder.first?.url { overIPv4 = await context.api.playsOnlyOverIPv4(video) }
        let http = context.environment.http
        async let audioTrack = Self.audioTrack(of: audio, http: http)
        let video = await Self.videoTracks(of: ladder, hdr: hdr, http: http, overIPv4: overIPv4)
        guard !video.isEmpty, let audioTrack = await audioTrack else {
            throw StreamUnavailable("no index of the audio or any of the \(ladder.count) video files")
        }
        load.logStep("[\(route)] tracks=\(video.map { "\($0.height)p \($0.track.codecs)" })")
        // The playlist starts at the resume position (EXT-X-START).
        let server = TrackServer(
            video: video, audio: audioTrack, audioChannels: audio.audioChannels,
            startSeconds: load.savedPositionToRestore, loadsOverIPv4: overIPv4)
        guard let playlist = await server.start() else { throw StreamUnavailable("server could not start") }
        return PreparedStream(
            item: AVPlayerItem(url: playlist), route: route, info: info, url: ladder.first?.url,
            formats: ladder.filter { format in server.video.contains { $0.format.height == format.height } },
            audio: audio, helper: server, startsAtResumePosition: true)
    }

    private static let userAgent = InnerTubeClients.MWEB.userAgent

    /// The files of `ladder` whose index could be read, the highest first.
    private static func videoTracks(
        of ladder: [VideoFormat], hdr: Bool, http: any MediaHTTP, overIPv4: Bool
    ) async -> [VideoTrack] {
        await withTaskGroup(of: VideoTrack?.self) { group in
            for format in ladder {
                guard let url = format.url else { continue }
                let file = StreamFile(url: url, userAgent: userAgent, http: http, overIPv4: overIPv4)
                group.addTask {
                    guard let (index, segments) = await file.webMIndex() else { return nil }
                    return VideoTrack(webM: index, format: format, hdr: hdr, segments: segments)
                }
            }
            var tracks: [VideoTrack] = []
            for await case let track? in group { tracks.append(track) }
            return tracks.sorted { $0.height > $1.height }
        }
    }

    /// The TV sign-in's file, while the video's can be another answer's: only those may need IPv4.
    private static func audioTrack(of format: VideoFormat, http: any MediaHTTP) async -> StreamTrack? {
        guard let url = format.url, let codecs = DASHToHLS.codecs(fromMimeType: format.mimeType),
            let index = await StreamFile(url: url, userAgent: userAgent, http: http).mp4Index()
        else { return nil }
        return StreamTrack(file: url, index: index, codecs: codecs)
    }
}
