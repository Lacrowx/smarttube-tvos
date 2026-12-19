import Foundation
import Network
import SmartTubeCore
import os

let remuxLog = Logger(subsystem: appSubsystem, category: "WebMRemux")

/// Plays YouTube's VP9 WebM files in AVPlayer, which can't read WebM: serves them as HLS from a
/// loopback HTTP server, rewrapping each cluster range (one per cue point, starting with a key
/// frame) as a fragmented-MP4 segment when AVPlayer asks for it. Audio is the MP4 audio file,
/// referenced by byte range. AVAssetResourceLoader can't supply HLS media segments, hence the
/// server. Downloads are in `WebMRemuxServer+Fetching.swift`, HTTP in `+HTTP.swift`.
final class WebMRemuxServer: @unchecked Sendable {

    struct Variant {
        let format: VideoFormat
        let url: URL
        let index: WebMIndex
        let configuration: VP9Configuration
        let initSegment: [UInt8]
        /// `index.segments`, computed once.
        let segments: [WebMIndex.Segment]
    }

    struct Audio {
        let url: URL
        let index: DASHSegmentIndex
        let codec: String
    }

    /// How the files are downloaded.
    struct Client {
        let userAgent: String
        let http: any MediaHTTP
    }

    struct SegmentKey: Hashable, Sendable {
        let variant: Int
        let number: Int
        var next: SegmentKey { SegmentKey(variant: variant, number: number + 1) }
    }

    let variants: [Variant]
    private let audio: Audio
    let client: Client
    /// Playlists, built once: they never change while the server runs.
    private let mediaPlaylists: [[UInt8]]
    private let audioPlaylist: [UInt8]
    private let multivariantWithoutStart: String
    private let lock = NSLock()
    private var cache: [SegmentKey: [UInt8]] = [:]
    private var cacheOrder: [SegmentKey] = []
    private var inFlight: [SegmentKey: Task<[UInt8]?, Never>] = [:]
    private var waiters = SegmentWaiters<SegmentKey>()
    private var listener: NWListener?
    private var listenerReady = false
    private var startSeconds: Double?
    private var playlistURL: URL?
    private static let cacheLimit = 4

    /// Internal (not private) for tests; the app builds servers with `prepare`.
    init(
        variants: [Variant], audio: Audio, userAgent: String, http: any MediaHTTP = URLSessionMediaHTTP()
    ) {
        self.variants = variants
        self.audio = audio
        client = Client(userAgent: userAgent, http: http)
        mediaPlaylists = variants.map { Array(WebMRemuxPlaylists.media(segments: $0.segments).utf8) }
        audioPlaylist = Array(DASHToHLS.mediaPlaylist(url: audio.url, index: audio.index).utf8)
        multivariantWithoutStart = Self.multivariant(variants: variants, audio: audio)
    }

    // MARK: Preparing

    /// Reads the WebM headers of `ladder` and the audio file's index; nil when none of the
    /// video files or the audio can be read.
    static func prepare(
        ladder: [VideoFormat], hdr: Bool, audio audioFormat: VideoFormat, client: Client
    ) async
        -> WebMRemuxServer?
    {
        guard let audioURL = audioFormat.url,
            let audioCodec = DASHToHLS.codecs(fromMimeType: audioFormat.mimeType)
        else { return nil }
        async let audioIndex = fetchAudioIndex(audioURL, client: client)
        let variants = await withTaskGroup(of: Variant?.self) { group in
            for format in ladder {
                guard let url = format.url else { continue }
                group.addTask {
                    guard let index = await fetchIndex(url, client: client) else { return nil }
                    let configuration = VP9Configuration(index: index, hdr: hdr)
                    return Variant(
                        format: format, url: url, index: index, configuration: configuration,
                        initSegment: FragmentedMP4.vp9InitSegment(
                            width: index.width, height: index.height, configuration: configuration),
                        segments: index.segments)
                }
            }
            var result: [Variant] = []
            for await variant in group { if let variant { result.append(variant) } }
            return result.sorted { $0.index.height > $1.index.height }
        }
        guard !variants.isEmpty, let audioIndex = await audioIndex else {
            remuxLog.error("prepare failed: variants=\(variants.count)")
            return nil
        }
        remuxLog.notice(
            "prepared \(variants.map { "\($0.index.height)p \($0.configuration.codecString)" }, privacy: .public) cues=\(variants.first?.index.cues.count ?? 0)"
        )
        return WebMRemuxServer(
            variants: variants, audio: Audio(url: audioURL, index: audioIndex, codec: audioCodec),
            userAgent: client.userAgent, http: client.http)
    }

    // MARK: Serving

    /// Starts listening on loopback; returns the multivariant playlist URL. With
    /// `startSeconds` the playlist tells AVPlayer to start there (`EXT-X-START`), so a resumed
    /// video doesn't first show its opening frame.
    func start(atSeconds startSeconds: Double? = nil) async -> URL? {
        lock.withLock { self.startSeconds = startSeconds }
        guard let listener = listen(on: .any) else { return nil }
        for _ in 0..<40 where (listener.port?.rawValue ?? 0) == 0 {
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard let port = listener.port?.rawValue, port != 0,
            let url = URL(string: "http://127.0.0.1:\(port)/multivariant.m3u8")
        else {
            stop()
            return nil
        }
        lock.withLock { playlistURL = url }
        return url
    }

    private func listen(on port: NWEndpoint.Port) -> NWListener? {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters, on: port) else { return nil }
        lock.withLock {
            self.listener = listener
            listenerReady = false
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            remuxLog.notice("listener: \(String(describing: state), privacy: .public)")
            guard let self, let listener else { return }
            switch state {
            case .ready: lock.withLock { if self.listener === listener { listenerReady = true } }
            case .failed: listenAgain(replacing: listener)
            default: break
            }
        }
        // NWListener requires a dispatch queue.
        listener.start(queue: .global(qos: .userInitiated))
        return listener
    }

    /// The listener failed (a suspended app can lose its sockets): listens again on the same
    /// port, which the playlists and the player's item point to, keeping the downloads and
    /// cache. Only once per listener that got ready, so a port that can't be had again stops.
    private func listenAgain(replacing failed: NWListener) {
        failed.cancel()
        let (current, port) = lock.withLock { () -> (Bool, NWEndpoint.Port?) in
            let port = listenerReady ? playlistURL?.port.flatMap { NWEndpoint.Port(rawValue: UInt16($0)) } : nil
            return (listener === failed, port)
        }
        guard current else { return }
        guard let port, listen(on: port) != nil else {
            remuxLog.error("listener failed and can't listen again: stopping")
            stop()
            return
        }
        // Stopped while the new listener started.
        guard lock.withLock({ playlistURL }) != nil else { return stop() }
        remuxLog.notice("listening again on \(port.rawValue)")
    }

    /// Whether `url` (an item's asset URL) is this server's playlist.
    func serves(_ url: URL) -> Bool {
        lock.withLock { playlistURL } == url
    }

    func stop() {
        let (listener, tasks) = lock.withLock {
            let state = (self.listener, Array(inFlight.values))
            self.listener = nil
            playlistURL = nil
            inFlight = [:]
            waiters = SegmentWaiters()
            cache = [:]
            cacheOrder = []
            return state
        }
        listener?.cancel()
        tasks.forEach { $0.cancel() }
    }

    /// The body and content type for `path`; nil when there is none (404). A segment request
    /// waits for its download as one of its waiters (see `segment(_:waits:)`).
    func resource(_ path: String) async -> (body: [UInt8], type: String)? {
        let playlist = "application/vnd.apple.mpegurl"
        switch WebMRemuxRoute(path: path) {
        case .multivariant: return (Array(multivariantPlaylist.utf8), playlist)
        case .audioPlaylist: return (audioPlaylist, playlist)
        case .mediaPlaylist(let variant) where mediaPlaylists.indices.contains(variant):
            return (mediaPlaylists[variant], playlist)
        case .initSegment(let variant) where variants.indices.contains(variant):
            return (variants[variant].initSegment, "video/mp4")
        case .segment(let variant, let number)
        where variants.indices.contains(variant) && variants[variant].segments.indices.contains(number):
            let key = SegmentKey(variant: variant, number: number)
            guard let body = await segment(key, waits: true) else { return nil }
            prefetch(key.next)
            return (body, "video/mp4")
        default:
            return nil
        }
    }

    var multivariantPlaylist: String {
        WebMRemuxPlaylists.starting(multivariantWithoutStart, atSeconds: lock.withLock { startSeconds })
    }

    private static func multivariant(variants: [Variant], audio: Audio) -> String {
        let hlsVariants = variants.enumerated().map { position, variant in
            let average = variant.format.bitrate ?? 0
            // The last segment is open-ended (size unknown) and left out.
            let sized = variant.segments.compactMap { segment in
                segment.end.map { (bytes: $0 - segment.start + 1, seconds: segment.durationSeconds) }
            }
            let target = DASHToHLS.targetDuration(variant.segments.map(\.durationSeconds))
            let peak = sized.isEmpty ? average : DASHToHLS.peakBitrate(segments: sized, targetDuration: target)
            return DASHToHLS.Variant(
                uri: "v\(position)/video.m3u8", codecs: variant.configuration.codecString, width: variant.index.width,
                height: variant.index.height, frameRate: max(variant.format.fps, 1), peakBitrate: max(peak, average),
                averageBitrate: average > 0 ? average : peak * 6 / 10)
        }
        return DASHToHLS.multivariantPlaylist(
            variants: hlsVariants, audioURI: "audio.m3u8", audioCodec: audio.codec,
            audioPeakBitrate: audio.index.peakBitrate, audioAverageBitrate: audio.index.averageBitrate)
    }

    // MARK: Segments

    /// The remuxed segment for `key`, from the cache, a running download or a new one. A
    /// player request `waits`: when every waiting request is gone (its connection closed), the
    /// download is cancelled. A new request also cancels the downloads nobody waits for any
    /// more, such as the prefetch of a segment the player skipped by seeking.
    private func segment(_ key: SegmentKey, waits: Bool) async -> [UInt8]? {
        let ticket = waits ? lock.withLock { waiters.join(key) } : nil
        let task: Task<[UInt8]?, Never> = lock.withLock {
            // Cancelled under the lock, so no other request joins one of them first.
            if waits {
                waiters.unwaited(among: Array(inFlight.keys), keeping: [key, key.next])
                    .forEach { inFlight[$0]?.cancel() }
            }
            if let cached = cache[key] { return Task { cached } }
            if let running = inFlight[key], !running.isCancelled { return running }
            let task = Task { [weak self] () -> [UInt8]? in await self?.remux(key) }
            inFlight[key] = task
            return task
        }
        let body =
            if let ticket {
                await withTaskCancellationHandler {
                    await task.value
                } onCancel: { [weak self] in
                    self?.abandon(ticket)
                }
            } else {
                await task.value
            }
        lock.withLock {
            if inFlight[key] == task { inFlight[key] = nil }
            if let ticket { _ = waiters.leave(ticket) }
            guard let body, cache[key] == nil else { return }
            cache[key] = body
            cacheOrder.append(key)
            while cacheOrder.count > Self.cacheLimit { cache[cacheOrder.removeFirst()] = nil }
        }
        return body
    }

    /// A waiting request went away: cancels the download when it was the last one waiting.
    private func abandon(_ ticket: SegmentWaiters<SegmentKey>.Ticket) {
        lock.withLock { if waiters.leave(ticket) { inFlight[ticket.key]?.cancel() } }
    }

    private func prefetch(_ key: SegmentKey) {
        guard variants[key.variant].segments.indices.contains(key.number) else { return }
        Task { _ = await segment(key, waits: false) }
    }

    private func remux(_ key: SegmentKey) async -> [UInt8]? {
        let variant = variants[key.variant]
        let segment = variant.segments[key.number]
        let started = Date()
        guard
            let data = await Self.fetchParallel(
                variant.url, start: segment.start, end: segment.end, client: client)
        else {
            remuxLog.error("segment \(variant.index.height)p #\(key.number) fetch failed or cancelled")
            return nil
        }
        let frames = variant.index.frames(inClusters: data)
        guard !frames.isEmpty else {
            remuxLog.error("segment \(variant.index.height)p #\(key.number): no frames")
            return nil
        }
        remuxLog.debug(
            "segment \(variant.index.height)p #\(key.number): \(data.count / 1_000_000) MB in \(Int(Date().timeIntervalSince(started) * 1000)) ms"
        )
        return FragmentedMP4.mediaSegment(sequence: UInt32(key.number + 1), frames: frames, endMs: segment.endMs)
    }
}
