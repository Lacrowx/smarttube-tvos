import AVFoundation
import SmartTubeCore

/// The load's own HLS stream, with a 360p fast start.
struct RegularRoute: StreamRoute {
    let info: PlayerInfo
    let playlist: URL

    /// The quality cap of the fast start, until the first frame is ready.
    static let fastStartResolution = CGSize(width: 640, height: 360)

    var route: PlaybackRoute { PlaybackRoute(.regular(hls: true)) }

    func prepare(for load: PlaybackSession, in context: RouteContext) async -> PreparedStream {
        load.logStep("[primary] trying \(playlist.logDescription)")
        let policy = HLSPlaybackPolicy.webPage
        // The master playlist also for a chosen quality: the variant playlists leave out the
        // alternate audio, and play silent. Hints on the item set the quality.
        let segmentServer = await context.streamServer(for: playlist, headers: policy.headers)
        let (asset, proxy) = policy.makeAsset(url: playlist, segmentServer: segmentServer)
        let item = AVPlayerItem(asset: asset)
        // Half a second of a low-bitrate variant is less than one segment, so the first frame comes
        // as soon as possible. Both limits go once the item is ready (`rampQuality`).
        item.preferredForwardBufferDuration = 0.5
        item.preferredMaximumResolution = Self.fastStartResolution
        item.preferredPeakBitRate = PlaybackQualityManager.peakBitRate(for: 360)
        return PreparedStream(
            item: item, route: route, info: info, url: playlist, formats: load.quality.availableFormats,
            hls: PreparedStream.HLS(policy: policy, variants: load.quality.hlsVariantURLs, proxy: proxy),
            helper: segmentServer)
    }
}
