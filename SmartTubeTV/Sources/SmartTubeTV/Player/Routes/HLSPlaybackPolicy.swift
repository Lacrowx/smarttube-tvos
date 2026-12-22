import AVFoundation
import SmartTubeCore
import VideoToolbox

/// Client-specific HLS settings used for both initial playback and quality changes.
struct HLSPlaybackPolicy: Equatable, Sendable {
    let userAgent: String
    let maximumHeight: Int?
    let filtersMasterManifest: Bool
    /// Video codecs the master manifest is filtered to (substring of `CODECS`); `nil` = no filter.
    let allowedVideoCodecs: [String]?
    /// The video's exact frame rate, for the filtered master manifest; `nil` = as YouTube rounds it.
    var exactFrameRate: Double?

    /// The load's own HLS stream: as served, asked for like a browser does.
    static let webPage = Self(
        userAgent: InnerTubeClients.Web.userAgent, maximumHeight: nil, filtersMasterManifest: false,
        allowedVideoCodecs: nil)

    /// - Parameters:
    ///   - allowsVP9: keep SDR VP9 (`vp09.00`) variants and drop the 1080p H.264 cap.
    ///   - allowsHDR: with `allowsVP9`, also keep HDR VP9 (`vp09.02`, PQ) variants.
    static func resolve(
        source: FallbackSource, isHLS: Bool, allowsVP9: Bool = false, allowsHDR: Bool = false
    ) -> Self {
        // Non-HLS files (muxed, DASH) are fetched with the iOS user agent.
        guard isHLS else {
            return Self(
                userAgent: InnerTubeClients.iOS.userAgent,
                maximumHeight: nil,
                filtersMasterManifest: false,
                allowedVideoCodecs: nil
            )
        }
        switch source.profile.hls {
        case .asServed(let userAgent):
            return Self(userAgent: userAgent, maximumHeight: nil, filtersMasterManifest: false, allowedVideoCodecs: nil)
        case .codecFiltered(let userAgent, let maximumH264Height):
            return Self(
                userAgent: userAgent,
                maximumHeight: allowsVP9 ? nil : maximumH264Height,
                filtersMasterManifest: true,
                allowedVideoCodecs: allowsVP9
                    ? (allowsHDR ? ["avc1", "vp09.00", "vp09.02"] : ["avc1", "vp09.00"]) : ["avc1"]
            )
        }
    }

    /// Opts in to Apple's supplemental VP9 decoder (tvOS 26.2+) on first access and reports
    /// whether VP9 hardware decode is then available. Without the opt-in VideoToolbox
    /// reports no VP9 decoder; with it, Apple TV 4K plays YouTube's VP9 HLS variants at 2160p
    /// (measured: 3840×2160, 0 dropped frames). `AVURLAsset.isPlayableExtendedMIMEType` still
    /// says `false` for `vp09` afterwards, so it is not used as a gate. The availability check
    /// always passes in the app (tvOS 27); it is there for the package's lower minimum.
    @MainActor static let vp9DecoderAvailable: Bool = {
        if #available(tvOS 26.2, *) {
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
        }
        return VTIsHardwareDecodeSupported(kCMVideoCodecType_VP9)
    }()

    /// Whether AV1 can be hardware-decoded (the tvOS "AV1" Video Codec choice).
    static var av1DecoderAvailable: Bool { VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) }

    var headers: StreamHeaders { StreamHeaders(userAgent: userAgent, fromYouTubePage: true) }

    /// The asset of the playlist at `url`, and the proxy that filters it when only some codecs are
    /// allowed, or leads to `segmentServer`. Keep the proxy as long as the asset plays: the
    /// resource loader holds it weakly.
    @MainActor
    func makeAsset(url: URL, segmentServer: IPv4StreamServer?) -> (asset: AVURLAsset, proxy: YTHLSProxyLoader?) {
        guard allowedVideoCodecs != nil || segmentServer != nil, let proxyURL = url.proxyURL else {
            return (AVURLAsset(url: url, options: headers.assetOptions), nil)
        }
        let proxy = YTHLSProxyLoader(
            ua: userAgent, maximumVideoHeight: maximumHeight, allowedVideoCodecs: allowedVideoCodecs,
            exactFrameRate: exactFrameRate, segmentServer: segmentServer)
        let asset = AVURLAsset(url: proxyURL, options: headers.assetOptions)
        asset.resourceLoader.setDelegate(proxy, queue: .global(qos: .userInitiated))
        return (asset, proxy)
    }

    /// An asset for an audio rendition playlist of the stream, requested as the stream's own playlists
    /// are, with a proxy of its own: the video item's must outlive a rendition that fails to open.
    @MainActor
    func makeAudioRenditionAsset(
        url: URL, segmentServer: IPv4StreamServer?
    ) -> (asset: AVURLAsset, proxy: YTHLSProxyLoader)? {
        guard let proxyURL = url.proxyURL else { return nil }
        let proxy = YTHLSProxyLoader(ua: userAgent, segmentServer: segmentServer)
        let asset = AVURLAsset(url: proxyURL, options: headers.assetOptions)
        asset.resourceLoader.setDelegate(proxy, queue: .global(qos: .userInitiated))
        return (asset, proxy)
    }

    func cappedHeight(requested: Int?) -> Int? {
        guard let maximumHeight else { return requested }
        return min(requested ?? maximumHeight, maximumHeight)
    }

    func allowsFormat(height: Int, mimeType: String) -> Bool {
        if let maximumHeight, height > maximumHeight { return false }
        // Adaptive WebM formats call SDR VP9 (profile 0) `codecs="vp9"`; HLS calls it `vp09.00`.
        let codecs = mimeType.replacingOccurrences(of: "\"vp9\"", with: "\"vp09.00\"")
        if let allowedVideoCodecs, !allowedVideoCodecs.contains(where: { codecs.contains($0) }) { return false }
        return true
    }

    /// Whether the master manifest keeps VP9 variants (tvOS with the VP9 decoder).
    var keepsVP9: Bool { allowedVideoCodecs?.contains("vp09.00") == true }

    /// Quality-menu formats for this stream. When VP9 variants are kept, YouTube's 1440p and
    /// 2160p exist only as VP9, which the adaptive formats list as WebM, so WebM VP9 is
    /// included, filtered to the allowed codecs, one entry per height and frame rate
    /// (H.264 first). Otherwise the usual MP4 list.
    func menuFormats(from formats: [SmartTubeCore.VideoFormat]) -> [SmartTubeCore.VideoFormat] {
        let mp4 = PlaybackQualityManager.deduplicatedVideoFormats(formats)
        guard keepsVP9 else { return mp4 }
        let vp9WebM = formats.filter {
            $0.url != nil && $0.height > 0 && $0.mimeType.hasPrefix("video/webm") && $0.codecShortLabel == "VP9"
        }
        var seen = Set<String>()
        return (mp4 + vp9WebM)
            .filter { allowsFormat(height: $0.height, mimeType: $0.mimeType) }
            .sorted {
                if $0.height != $1.height { return $0.height > $1.height }
                if $0.fps != $1.fps { return $0.fps > $1.fps }
                return $0.mimeType.contains("avc1") && !$1.mimeType.contains("avc1")
            }
            .filter { seen.insert("\($0.height)@\($0.fps)").inserted }
    }
}
