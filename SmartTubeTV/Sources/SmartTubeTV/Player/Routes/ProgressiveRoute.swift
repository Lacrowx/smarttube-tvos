import AVFoundation
import SmartTubeCore

/// A client's progressive file: video and sound in one, at 360p.
struct ProgressiveRoute: StreamRoute {
    let attempt: StreamAttempt
    let info: PlayerInfo
    let file: URL

    var route: PlaybackRoute { PlaybackRoute(.attempt(attempt)) }

    func prepare(for load: PlaybackSession, in context: RouteContext) async -> PreparedStream {
        load.logStep("[\(attempt)] trying \(file.logDescription)")
        let headers = StreamHeaders(userAgent: InnerTubeClients.iOS.userAgent)
        let server = await context.streamServer(for: file, headers: headers)
        return PreparedStream(
            item: AVPlayerItem(
                asset: AVURLAsset(url: server?.address(of: file) ?? file, options: headers.assetOptions)),
            route: route, info: info, url: file,
            // Not the richer list of an earlier try: its files were refused and can't play.
            formats: PlaybackQualityManager.deduplicatedVideoFormats(info.formats),
            helper: server)
    }
}
