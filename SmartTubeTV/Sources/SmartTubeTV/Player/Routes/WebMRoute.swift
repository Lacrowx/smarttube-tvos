import AVFoundation
import SmartTubeCore

/// VP9 as WebM files, which `WebMRemuxServer` rewraps on this device: after a network block the TV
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
        // The audio rendition is played from MP4 byte ranges (DASHToHLS reads MP4 indexes only),
        // the original-language track first, as on the other routes.
        guard ladder.contains(where: { $0.nominalHeight >= conditions.minimumUHDHeight }),
            let audio = info.bestAdaptiveAudioFormat(upToChannels: conditions.audioChannels)
        else { return nil }
        route = PlaybackRoute(.webM(hdr: hdr, tvSignIn: tvSignIn))
        self.info = info
        self.hdr = hdr
        self.ladder = ladder
        self.audio = audio
    }

    func prepare(for load: PlaybackSession, in context: RouteContext) async throws -> PreparedStream {
        var client = WebMRemuxServer.Client(
            userAgent: InnerTubeClients.MWEB.userAgent, http: context.environment.http)
        if let video = ladder.first?.url, await context.api.playsOnlyOverIPv4(video) {
            client.connections = .ipv4
        }
        // The playlist starts at the resume position (EXT-X-START).
        guard
            let server = await WebMRemuxServer.prepare(ladder: ladder, hdr: hdr, audio: audio, client: client),
            let playlist = await server.start(atSeconds: load.savedPositionToRestore)
        else { throw StreamUnavailable("server could not start") }
        return PreparedStream(
            item: AVPlayerItem(url: playlist), route: route, info: info, url: ladder.first?.url,
            formats: ladder.filter { format in server.variants.contains { $0.format.height == format.height } },
            audio: audio, helper: server, startsAtResumePosition: true)
    }
}
