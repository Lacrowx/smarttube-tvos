import Foundation
import Network
import SmartTubeCore
import os

private let trackLog = Logger(subsystem: appSubsystem, category: "TrackServer")

/// Serves tracks AVPlayer can't load or read itself as an HLS stream from this device. A segment is passed
/// on while it arrives, one download for each of AVPlayer's requests: so AVPlayer measures the real speed,
/// picks the quality by it, and doesn't give up on a slow connection.
final class TrackServer: StreamHelper {
    let video: [VideoTrack]
    /// Whether the video's segments come over IPv4 (`InnerTubeAPI.playsOnlyOverIPv4`).
    let loadsOverIPv4: Bool
    private let server: LoopbackHTTPServer
    /// The track whose segment failed last.
    private let failedTrack = OSAllocatedUnfairLock<Int?>(initialState: nil)
    /// Whether the last segment that didn't come was one of the audio.
    var soundFailedLast: Bool { failedTrack.withLock { $0 } == video.count }

    private struct Content: Sendable {
        let multivariantPlaylist: String
        /// The video's, then the audio's.
        let tracks: [StreamTrack]
    }

    /// - Parameter startSeconds: where the playlist tells AVPlayer to start (`EXT-X-START`), so a resumed video
    ///   doesn't first show its opening frame.
    init(
        video: [VideoTrack], audio: StreamTrack, audioChannels: Int?, startSeconds: Double? = nil,
        loadsOverIPv4: Bool = false
    ) {
        self.video = video
        self.loadsOverIPv4 = loadsOverIPv4
        let multivariantPlaylist = DASHToHLS.multivariantPlaylist(
            variants: video.enumerated().map { $1.variant(uri: "\($0)/media.m3u8") },
            audioURI: "\(video.count)/media.m3u8", audioCodec: audio.codecs, audioPeakBitrate: audio.peakBitrate,
            audioAverageBitrate: audio.averageBitrate, audioChannels: audioChannels)
        let content = Content(
            multivariantPlaylist: TrackServerPlaylists.starting(multivariantPlaylist, atSeconds: startSeconds),
            tracks: video.map(\.track) + [audio])
        server = LoopbackHTTPServer { [failedTrack] request, connection in
            await Self.respond(to: request, on: connection, with: content) { track in
                failedTrack.withLock { $0 = track }
            }
        }
    }

    /// Starts the server; returns the address of the multivariant playlist, nil when it can't listen.
    func start() async -> URL? {
        guard await server.start() else { return nil }
        return server.address?.appending(path: "multivariant.m3u8")
    }

    func stop() { server.stop() }

    // MARK: Serving

    private static func respond(
        to request: LoopbackHTTPRequest, on connection: NWConnection, with content: Content,
        noteFailure: @Sendable (_ track: Int) -> Void
    ) async {
        defer { connection.finish() }
        if case .segment(let track, let number) = TrackServerPath(request.path), request.method != "HEAD",
            content.tracks.indices.contains(track), let segments = content.tracks[track].segments,
            segments.lengths.indices.contains(number)
        {
            return await passOn(number, of: segments, to: connection, path: request.path) { noteFailure(track) }
        }
        guard let resource = resource(request.path, in: content) else {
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

    private static func resource(_ path: String, in content: Content) -> (body: Data, type: String)? {
        let playlistType = "application/vnd.apple.mpegurl"
        switch TrackServerPath(path) {
        case .multivariant:
            return (Data(content.multivariantPlaylist.utf8), playlistType)
        case .playlist(let track) where content.tracks.indices.contains(track):
            return (Data(content.tracks[track].playlist.utf8), playlistType)
        case .initSegment(let track) where content.tracks.indices.contains(track):
            return content.tracks[track].segments.map { ($0.initSegment, StreamTrack.contentType) }
        default:
            return nil
        }
    }

    /// - Parameter noteFailure: called before AVPlayer learns that the segment doesn't come, so that the recovery
    ///   finds it noted. Not when AVPlayer gave the segment up.
    private static func passOn(
        _ number: Int, of segments: StreamTrack.Segments, to connection: NWConnection, path: String,
        noteFailure: () -> Void
    ) async {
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
            guard !Task.isCancelled else { return }
            noteFailure()
            trackLog.error("\(path, privacy: .public): \(String(describing: error), privacy: .public)")
            // Otherwise the body ends sooner than announced, which AVPlayer notices.
            guard !headerIsOut else { return }
            let isServerError = (error as? StreamFile.HTTPRefusal).map { $0.status >= 500 } ?? false
            let mayPass = isServerError || FreshURLRetry.isRetryable(status: nil, error: error)
            let refusal = mayPass ? LoopbackHTTPResponse.badGateway : LoopbackHTTPResponse.gone
            try? await connection.send(Data(refusal.utf8))
        }
    }
}
