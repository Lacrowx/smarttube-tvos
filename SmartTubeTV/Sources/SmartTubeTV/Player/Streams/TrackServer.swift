import AVFoundation
import Foundation
import Network
import SmartTubeCore
import os

private let trackLog = Logger(subsystem: appSubsystem, category: "TrackServer")

/// Serves tracks AVPlayer can't load or read itself as an HLS stream from this device. A segment is passed
/// on while it arrives, one download for each of AVPlayer's requests: so AVPlayer measures the real speed,
/// picks the quality by it, and doesn't give up on a slow connection.
final class TrackServer: HLSServer {
    let video: [VideoTrack]
    /// Whether the video's segments come over IPv4 (`InnerTubeAPI.playsOnlyOverIPv4`).
    let loadsOverIPv4: Bool
    let multivariantPlaylist: String
    private let audio: Audio
    private let previewSegments = PreviewSegmentLoader()
    private let server: LoopbackHTTPServer
    /// The track whose segment failed last.
    private let failedTrack = OSAllocatedUnfairLock<Int?>(initialState: nil)
    /// Whether the last segment that didn't come was one of the audio.
    var soundFailedLast: Bool {
        let sound = video.count..<video.count + audio.renditions.count
        return failedTrack.withLock { $0 }.map(sound.contains) ?? false
    }

    /// AVPlayer has asked for the same segment twice and given it up without a byte. A connection gone silent is
    /// replaced after the first time.
    let silence: AsyncStream<Void>?

    /// The video's sound, which can be there in several languages.
    struct Audio: Sendable {
        /// The one to start with.
        let track: StreamTrack
        let channels: Int?
        let renditions: [Rendition]

        struct Rendition: Sendable {
            var language: String?
            var isOriginal = true
            let track: LateTrack
        }

        init(_ track: StreamTrack, channels: Int?, renditions: [Rendition] = []) {
            self.track = track
            self.channels = channels
            self.renditions = renditions.isEmpty ? [Rendition(track: LateTrack(track))] : renditions
        }
    }

    /// The small file the scrub previews come from.
    struct Previews: Sendable {
        let format: VideoFormat
        let track: LateTrack
    }

    private struct Content: Sendable {
        let multivariantPlaylist: String
        /// The video's, then the audio's, then the previews'.
        let tracks: [LateTrack]
    }

    /// - Parameter startSeconds: where the playlist tells AVPlayer to start (`EXT-X-START`), so a resumed video
    ///   doesn't first show its opening frame.
    init(
        video: [VideoTrack], audio: Audio, previews: Previews? = nil, startSeconds: Double? = nil,
        loadsOverIPv4: Bool = false
    ) {
        self.video = video
        self.audio = audio
        self.loadsOverIPv4 = loadsOverIPv4
        let playlist = DASHToHLS.multivariantPlaylist(
            variants: video.enumerated().map { $1.variant(uri: "\($0)/media.m3u8") },
            audio: audio.renditions.enumerated().map { $1.entry(uri: "\(video.count + $0)/media.m3u8") },
            audioCodec: audio.track.codecs, audioPeakBitrate: audio.track.peakBitrate,
            audioAverageBitrate: audio.track.averageBitrate, audioChannels: audio.channels,
            previews: previews?.variant(uri: "\(video.count + audio.renditions.count)/media.m3u8"))
        let sound = audio.renditions.map(\.track)
        let keyframes = previews.map { previews in
            LateTrack { await previews.track.value()?.keyframesOnly(ofTrack: video.count + sound.count) }
        }
        multivariantPlaylist = TrackServerPlaylists.starting(playlist, atSeconds: startSeconds)
        let content = Content(
            multivariantPlaylist: multivariantPlaylist,
            tracks: video.map { LateTrack($0.track) } + sound + [keyframes].compactMap(\.self))
        let (silence, continuation) = AsyncStream.makeStream(of: Void.self)
        self.silence = silence
        let beginning = Beginning(
            videoTracks: video.count, tracks: video.count + audio.renditions.count, silence: continuation)
        server = LoopbackHTTPServer { [failedTrack] request, connection in
            await Self.respond(to: request, on: connection, with: content, beginning: beginning) { track in
                failedTrack.withLock { $0 = track }
            }
        }
    }

    /// Starts the server; returns the address of the multivariant playlist, nil when it can't listen.
    func start() async -> URL? {
        guard await server.start() else { return nil }
        return server.address?.appending(path: "multivariant.m3u8")
    }

    /// Starts the server; returns the item that plays its stream, nil when it can't listen.
    func startItem() async -> AVPlayerItem? {
        guard let playlist = await start() else { return nil }
        let asset = AVURLAsset(url: playlist)
        previewSegments.server = server.address
        asset.resourceLoader.setDelegate(previewSegments, queue: .global(qos: .userInitiated))
        return AVPlayerItem(asset: asset)
    }

    /// The playlist of the sound alone, in `language` when it is there in several.
    func audioPlaylist(in language: String?) -> URL? {
        let picked = audio.renditions.firstIndex { $0.language != nil && $0.language == language }
        let index = picked ?? audio.renditions.firstIndex(where: \.isOriginal) ?? 0
        return server.address?.appending(path: "\(video.count + index)/media.m3u8")
    }

    func stop() { server.stop() }

    // MARK: Serving

    private static func respond(
        to request: LoopbackHTTPRequest, on connection: NWConnection, with content: Content, beginning: Beginning,
        noteFailure: @Sendable (_ track: Int) -> Void
    ) async {
        defer { connection.finish() }
        if case .segment(let track, let number) = TrackServerPath(request.path), request.method != "HEAD",
            content.tracks.indices.contains(track), let segments = await content.tracks[track].value()?.segments,
            segments.lengths.indices.contains(number)
        {
            let isBegun = await passOn(number, of: segments, to: connection, path: request.path) { noteFailure(track) }
            return beginning.note(segment: number, ofTrack: track, isBegun: isBegun)
        }
        guard let resource = await resource(request.path, in: content) else {
            trackLog.error("404 \(request.path, privacy: .public)")
            try? await connection.send(Data(LoopbackHTTPResponse.notFound.utf8))
            return
        }
        let range = ByteRange.resolve(request.range, length: resource.body.count)
        let header = LoopbackHTTPResponse.header(for: range, length: resource.body.count, contentType: resource.type)
        try? await connection.send(Data(header.utf8))
        guard request.method != "HEAD" else { return }
        switch range {
        case .full: try? await connection.send(resource.body)
        case .partial(let bytes): try? await connection.send(resource.body[bytes])
        case .unsatisfiable: break
        }
    }

    private static func resource(_ path: String, in content: Content) async -> (body: Data, type: String)? {
        switch TrackServerPath(path) {
        case .multivariant:
            return (Data(content.multivariantPlaylist.utf8), playlistType)
        case .playlist(let track) where content.tracks.indices.contains(track):
            return await content.tracks[track].value().map { (Data($0.playlist.utf8), playlistType) }
        case .initSegment(let track) where content.tracks.indices.contains(track):
            return await content.tracks[track].value()?.segments.map { ($0.initSegment, StreamTrack.contentType) }
        default:
            return nil
        }
    }

    /// - Parameter noteFailure: called before AVPlayer learns that the segment doesn't come, so that the recovery
    ///   finds it noted. Not when AVPlayer gave the segment up.
    /// - Returns: whether AVPlayer got any of the segment.
    private static func passOn(
        _ number: Int, of segments: StreamTrack.Segments, to connection: NWConnection, path: String,
        noteFailure: () -> Void
    ) async -> Bool {
        var headerIsOut = false
        do {
            try await segments.deliver(number) { bytes in
                if !headerIsOut {
                    let header = LoopbackHTTPResponse.header(
                        for: .full, length: segments.lengths[number], contentType: StreamTrack.contentType)
                    try await connection.send(Data(header.utf8))
                    headerIsOut = true
                }
                try await connection.send(bytes)
            }
        } catch {
            guard !Task.isCancelled else { return headerIsOut }
            noteFailure()
            trackLog.error("\(path, privacy: .public): \(String(describing: error), privacy: .public)")
            // Otherwise the body ends sooner than announced, which AVPlayer notices.
            guard !headerIsOut else { return true }
            try? await connection.send(Data(refusal(for: error).utf8))
        }
        return headerIsOut
    }
}

extension TrackServer {
    static let playlistType = "application/vnd.apple.mpegurl"

    /// What AVPlayer gets instead of a segment that failed to come with `error`.
    static func refusal(for error: any Error) -> String {
        let isServerError = (error as? StreamFile.HTTPRefusal).map { $0.status >= 500 } ?? false
        let mayPass = isServerError || FreshURLRetry.isRetryable(status: nil, error: error)
        return mayPass ? LoopbackHTTPResponse.badGateway : LoopbackHTTPResponse.gone
    }

    /// Whether the picture and the sound have begun to arrive.
    fileprivate final class Beginning: Sendable {
        private struct Segment: Hashable {
            let isSound: Bool
            let number: Int
        }

        private let videoTracks: Int
        private let tracks: Int
        private let silence: AsyncStream<Void>.Continuation
        private let state = OSAllocatedUnfairLock(initialState: (begun: Set<Bool>(), missed: Set<Segment>()))

        /// - Parameters:
        ///   - videoTracks: how many of the server's tracks are the picture's, which come first.
        ///   - tracks: how many are the picture's or the sound's. The rest are previews.
        init(videoTracks: Int, tracks: Int, silence: AsyncStream<Void>.Continuation) {
            self.videoTracks = videoTracks
            self.tracks = tracks
            self.silence = silence
        }

        func note(segment number: Int, ofTrack track: Int, isBegun: Bool) {
            guard track < tracks else { return }
            // Another quality's segment of the same number stands for the same part of the video.
            let segment = Segment(isSound: track >= videoTracks, number: number)
            let missedAgain = state.withLock { state in
                if isBegun { state.begun.insert(segment.isSound) }
                return !state.begun.contains(segment.isSound) && !state.missed.insert(segment).inserted
            }
            if missedAgain { silence.yield() }
        }
    }
}

extension TrackServer.Audio.Rendition {
    fileprivate func entry(uri: String) -> DASHToHLS.AudioRendition {
        guard let language else { return DASHToHLS.AudioRendition(uri: uri) }
        return DASHToHLS.AudioRendition(
            uri: uri, name: Locale.current.localizedString(forIdentifier: language) ?? language, language: language,
            isOriginal: isOriginal)
    }
}

extension TrackServer.Previews {
    fileprivate func variant(uri: String) -> DASHToHLS.Variant {
        DASHToHLS.Variant(
            uri: uri, codecs: DASHToHLS.codecs(fromMimeType: format.mimeType) ?? "",
            width: format.width > 0 ? format.width : format.height * 16 / 9, height: format.height,
            frameRate: Double(format.fps), peakBitrate: format.bitrate ?? 0,
            averageBitrate: format.bitrate ?? 0)
    }
}
