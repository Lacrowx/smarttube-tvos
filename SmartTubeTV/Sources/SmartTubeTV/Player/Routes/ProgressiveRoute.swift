import AVFoundation
import SmartTubeCore

/// A client's progressive file: video and sound in one, at 360p.
struct ProgressiveRoute: StreamRoute {
    let attempt: StreamAttempt
    let info: PlayerInfo
    let file: URL

    var route: PlaybackRoute { PlaybackRoute(.attempt(attempt)) }

    func prepare(for load: PlaybackSession, in context: RouteContext) throws -> PreparedStream {
        load.logStep("[\(attempt)] trying \(file.logDescription)")
        // The TV client's SABR URLs serve binary data, which AVPlayer can't open (-11828).
        guard !file.absoluteString.contains("c=TVHTML5") else {
            throw StreamUnavailable("SABR (c=TVHTML5), not a playable MP4")
        }
        let headers = StreamHeaders(userAgent: InnerTubeClients.iOS.userAgent)
        return PreparedStream(
            item: AVPlayerItem(asset: AVURLAsset(url: file, options: headers.assetOptions)),
            route: route, info: info, url: file,
            // Not the richer list of an earlier try: its files were refused and can't play.
            formats: PlaybackQualityManager.deduplicatedVideoFormats(info.formats))
    }
}
