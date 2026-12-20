import AVFoundation
import SmartTubeCore

// MARK: - Format selection and bitrate caps

extension PlaybackQualityManager {
    /// Quality options for an HLS stream once its manifest's variant heights are known:
    /// normally the playable formats the manifest also offers. When the response's video
    /// formats carry no URLs (SABR-only) they say nothing about
    /// the stream, so the options are the manifest's own heights, highest first, labelled
    /// with YouTube's tier (a 2:1 video's 1920×960 variant is "1080p").
    nonisolated static func hlsQualityOptions(
        playable: [VideoFormat], response: [VideoFormat], variants: [Int: URL]
    ) -> [VideoFormat] {
        let sabrOnly = response.contains { $0.mimeType.hasPrefix("video/") && $0.url == nil }
        guard sabrOnly else { return playable.filter { variants.keys.contains($0.height) } }
        let tiers = AppSettings.VideoQuality.allCases.compactMap(\.maxHeight)
        return variants.keys.sorted(by: >).map { height in
            let tier = tiers.filter { $0 >= height }.min() ?? height
            return VideoFormat(
                label: "\(tier)p", width: 0, height: height, fps: 30, mimeType: "video/mp4",
                url: variants[height])
        }
    }

    /// Returns all playable video-only formats for the quality picker, sorted for display.
    ///
    /// Only `video/mp4` formats are included. WebM/VP9 is excluded because:
    /// - AVFoundation does not play VP9/WebM DASH files (VP9 plays through HLS or the WebM remux).
    /// - YouTube's VP9 DASH streams (itag 278/598) return HTTP 403 to these clients, causing
    ///   quality switches to silently hang in `.unknown` status forever.
    ///
    /// Multiple formats at the same height (e.g. H.264 and AV1 at 1080p) are each shown
    /// as separate picker entries — the picker label includes the codec ("1080p H.264",
    /// "1080p AV1"). Selecting a specific entry uses that format's URL directly, so the
    /// user gets exactly the codec they tapped.
    nonisolated static func deduplicatedVideoFormats(_ formats: [VideoFormat]) -> [VideoFormat] {
        let candidates = formats.filter {
            $0.url != nil && $0.height > 0 && $0.mimeType.hasPrefix("video/mp4")
        }
        return candidates.sorted(by: {
            if $0.height != $1.height { return $0.height > $1.height }
            if $0.fps != $1.fps { return $0.fps > $1.fps }
            let lhsH264 = $0.mimeType.contains("avc1")
            let rhsH264 = $1.mimeType.contains("avc1")
            if lhsH264 != rhsH264 { return lhsH264 }
            return ($0.bitrate ?? 0) > ($1.bitrate ?? 0)
        })
    }

    /// H.264 first avoids the Android-client pot token (HTTP 403).
    static func selectBestVideoFormat(
        from formats: [VideoFormat],
        preferredMaxHeight: Int?,
        preferH264: Bool = true
    ) -> VideoFormat? {
        let videoOnly = formats.filter {
            $0.mimeType.hasPrefix("video/mp4") && !$0.mimeType.contains(", ") && $0.url != nil
        }
        func sortKey(_ lhs: VideoFormat, _ rhs: VideoFormat) -> Bool {
            if preferH264 {
                let lH264 = lhs.mimeType.contains("avc1")
                let rH264 = rhs.mimeType.contains("avc1")
                if lH264 != rH264 { return lH264 }
            }
            if lhs.height != rhs.height { return lhs.height > rhs.height }
            return (lhs.bitrate ?? 0) > (rhs.bitrate ?? 0)
        }
        guard let maxH = preferredMaxHeight else {
            return videoOnly.sorted(by: sortKey).first
        }
        let capped = videoOnly.filter { $0.height <= maxH }
        return capped.sorted(by: sortKey).first
            ?? videoOnly.sorted(by: sortKey).first
    }

    /// The quality menu with an answer's `formats`: the one it has, unless theirs offers more.
    func richerMenu(_ formats: [VideoFormat]) -> [VideoFormat] {
        let offersMore =
            formats.count > availableFormats.count
            || (formats.map(\.height).max() ?? 0) > (availableFormats.map(\.height).max() ?? 0)
        return offersMore || availableFormats.isEmpty ? formats : availableFormats
    }

    /// Returns `true` when `url` contains `rqh=1`, indicating YouTube CDN Proof-of-Origin
    /// enforcement. Without a PO token, the CDN holds the TCP connection open indefinitely
    /// instead of rejecting the request — `AVURLAsset.loadTracks` hangs forever on these.
    static func urlHasRqhEnforcement(_ url: URL) -> Bool {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            return false
        }
        let hasRqh = items.contains(where: { $0.name == "rqh" && $0.value == "1" })
        return hasRqh
    }

    static let bitRateCaps: [Int: Double] = [
        2160: 45_000_000,
        1440: 20_000_000,
        1080: 15_000_000,
        720: 8_000_000,
        480: 4_000_000,
        360: 1_500_000,
    ]

    static func peakBitRate(for height: Int) -> Double {
        if let exact = bitRateCaps[height] { return exact }
        let sortedKeys = bitRateCaps.keys.sorted()
        let lower = sortedKeys.last(where: { $0 <= height }) ?? sortedKeys.first ?? 480
        return bitRateCaps[lower] ?? 4_000_000
    }
}

extension AVPlayerItem {
    /// Keeps AVPlayer to the HLS variants of at most `height` lines; nil for Auto, every variant.
    func capQuality(at height: Int?) {
        preferredMaximumResolution = height.map { CGSize(width: $0 * 4, height: $0) } ?? .zero
        preferredPeakBitRate = height.map { PlaybackQualityManager.peakBitRate(for: $0) } ?? 0
    }

    /// Keeps an item whose own playlist holds every quality (the AV1 playlist, the WebM remux
    /// item) to at most `height` lines; nil for Auto. Only the resolution is capped: those playlists
    /// declare their own peak bitrates, and a fixed bitrate cap could exclude the very rung picked
    /// on a high-bitrate video.
    func capResolution(at height: Int?) {
        preferredMaximumResolution = height.map { CGSize(width: $0 * 4, height: $0) } ?? .zero
        preferredPeakBitRate = 0
    }
}
