@preconcurrency import AVFoundation
import SmartTubeCore

/// A client's AV1 files, up to 2160p. Every HLS manifest YouTube serves without VP9 tops out at
/// 1080p H.264, but the adaptive files include AV1 above that. AVURLAsset opens those fragmented
/// MP4 files slowly and the CDN throttles requests over ~10 MB, so each file's `sidx` index is
/// turned into an HLS playlist of byte ranges (`DASHToHLS`) that AVPlayer plays natively, with every
/// height as a variant for ABR.
struct AV1Route: StreamRoute {
    let route: PlaybackRoute
    let info: PlayerInfo
    private let ladder: [VideoFormat]
    private let audio: VideoFormat
    private let audioURL: URL
    private let audioCodec: String
    /// A height another stream has too isn't worth this one.
    private let minimumHeight: Int

    nonisolated private static let headers = StreamHeaders(userAgent: InnerTubeClients.VisionOS.userAgent)

    /// Nil when the answer has no such files above `conditions.minimumUHDHeight`.
    /// - Parameter tvSignIn: why the answer is the TV sign-in's; nil for VisionOS's.
    init?(_ info: PlayerInfo, tvSignIn: PlaybackRoute.TVSignInUse?, conditions: StreamPlan.Conditions) {
        let minimumHeight = conditions.minimumUHDHeight
        // HDR videos only have 10-bit PQ AV1; those count only when the display can show HDR.
        let ladder = info.av1VideoLadder(maximumHeight: conditions.maximumHeight, allowsHDR: conditions.allowsHDR)
        guard ladder.contains(where: { $0.nominalHeight >= minimumHeight }),
            let audio = conditions.audio(of: info),
            let audioURL = audio.url,
            let audioCodec = DASHToHLS.codecs(fromMimeType: audio.mimeType)
        else { return nil }
        route = PlaybackRoute(.av1(tvSignIn: tvSignIn))
        self.info = info
        self.ladder = ladder
        self.audio = audio
        self.audioURL = audioURL
        self.audioCodec = audioCodec
        self.minimumHeight = minimumHeight
    }

    func prepare(for load: PlaybackSession, in context: RouteContext) async throws -> PreparedStream {
        let previewFormat = ScrubPreviews.source(among: info.formats)
        // One server loads all segments. Video files of another answer than the audio's may need it alone.
        if let video = ladder.first?.url {
            let videoNeedsIPv4 = await context.api.playsOnlyOverIPv4(video)
            guard await context.api.playsOnlyOverIPv4(audioURL) == videoNeedsIPv4 else {
                throw StreamUnavailable("video and audio need different connections")
            }
        }
        let segmentServer = await context.streamServer(for: audioURL, headers: Self.headers)
        let indexes = await Self.indexes(
            of: ladder.compactMap(\.url) + [audioURL] + [previewFormat?.url].compactMap(\.self),
            http: context.environment.http, over: segmentServer == nil ? .shared : .ipv4)
        guard let audioIndex = indexes[audioURL] else { throw StreamUnavailable("audio index unavailable") }
        guard ladder.contains(where: { $0.nominalHeight >= minimumHeight && $0.url.map { indexes[$0] != nil } == true })
        else { throw StreamUnavailable("UHD index unavailable") }
        var playlists = await Self.mediaPlaylists(
            ladder: ladder, audioURL: audioURL, audioIndex: audioIndex, previewFormat: previewFormat,
            indexes: indexes)
        playlists.texts["master.m3u8"] = DASHToHLS.multivariantPlaylist(
            variants: playlists.variants, audioURI: "audio.m3u8", audioCodec: audioCodec,
            audioPeakBitrate: audioIndex.peakBitrate, audioAverageBitrate: audioIndex.averageBitrate,
            audioChannels: audio.audioChannels, previews: playlists.previews)
        load.logStep(
            "[\(route)] DASH→HLS variants=\(playlists.variants.map { "\($0.height)p \($0.videoRange)" }) audio=\(audio.mimeType) previews=\(playlists.previews != nil)"
        )
        let loader = InMemoryPlaylistLoader(playlists: playlists.texts, segmentServer: segmentServer)
        guard let asset = loader.makeAsset(multivariantName: "master.m3u8") else {
            throw StreamUnavailable("no address for the playlist")
        }
        return PreparedStream(
            item: AVPlayerItem(asset: asset), route: route, info: info, url: ladder.first?.url,
            formats: ladder.filter { playlists.heights.contains($0.height) }, audio: audio, helper: loader)
    }

    /// The index of each file that has one: its init section and `sidx`, in the first 256 KB.
    private static func indexes(
        of urls: [URL], http: any MediaHTTP, over connections: MediaConnections
    ) async -> [URL: DASHSegmentIndex] {
        await withTaskGroup(of: (URL, DASHSegmentIndex?).self) { group in
            for url in urls {
                group.addTask { (url, await Self.fetchDASHIndex(url, http: http, over: connections)) }
            }
            var result: [URL: DASHSegmentIndex] = [:]
            for await (url, index) in group { result[url] = index }
            return result
        }
    }

    private struct Playlists: Sendable {
        /// By name, as the variants refer to them.
        var texts: [String: String]
        var variants: [DASHToHLS.Variant] = []
        var heights: Set<Int> { Set(variants.map(\.height)) }
        var previews: DASHToHLS.Variant?
    }

    /// The media playlists over the byte ranges of the audio file (`audio.m3u8`), of each
    /// indexed AV1 file (`video<height>.m3u8`) and of the scrub previews' file
    /// (`previews.m3u8`), with the variant entry of each video one. Built
    /// off the main actor: every file has a line per fragment, each with its long signed URL.
    @concurrent
    nonisolated private static func mediaPlaylists(
        ladder: [VideoFormat], audioURL: URL, audioIndex: DASHSegmentIndex, previewFormat: VideoFormat?,
        indexes: [URL: DASHSegmentIndex]
    ) async -> Playlists {
        var playlists = Playlists(texts: [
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
            frameRate: DASHToHLS.frameRate(declared: format.fps, exact: index.frameRate),
            peakBitrate: index.peakBitrate, averageBitrate: index.averageBitrate)
    }

    /// Reads the init section and `sidx` index from the start of a DASH file.
    nonisolated private static func fetchDASHIndex(
        _ url: URL, http: any MediaHTTP, over connections: MediaConnections
    ) async -> DASHSegmentIndex? {
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setHeaders(headers)
        request.setValue("bytes=0-262143", forHTTPHeaderField: "Range")
        guard let (data, response) = try? await http.data(for: request, over: connections),
            let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode)
        else { return nil }
        return DASHSegmentIndex.parse(data)
    }
}
