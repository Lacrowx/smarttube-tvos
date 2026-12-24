import AVFoundation
import Foundation
import Network
import SmartTubeCore
import os

private let liveLog = Logger(subsystem: appSubsystem, category: "LiveServer")

/// Serves a live SABR stream as an HLS stream from this device. YouTube is asked how far the stream has got whenever
/// AVPlayer loads a playlist again; a segment is passed on while it arrives, as in `TrackServer`.
final class LiveServer: HLSServer, Sendable {
    let multivariantPlaylist: String
    let loadsOverIPv4: Bool
    /// YouTube holds a segment until it is there. AVPlayer would count that wait as part of the transfer.
    var transferred: Transferred? { transfers.withLock { $0 } }
    private let transfers = OSAllocatedUnfairLock(initialState: Transferred())
    private let server: LoopbackHTTPServer

    init(video: [SABRFile], audio: SABRFile, timeline: LiveTimeline, clock: PlaybackClock = PlaybackClock()) {
        loadsOverIPv4 = audio.overIPv4
        let sound = audio.format.description
        let playlist = DASHToHLS.multivariantPlaylist(
            variants: video.enumerated().map { $1.liveVariant(uri: "\($0)/media.m3u8") },
            audioURI: "\(video.count)/media.m3u8", audioCodec: DASHToHLS.codecs(fromMimeType: sound.mimeType) ?? "",
            audioPeakBitrate: sound.bitrate ?? 0, audioAverageBitrate: sound.bitrate ?? 0,
            audioChannels: sound.audioChannels)
        multivariantPlaylist = playlist
        let broadcast = LiveBroadcast(timeline, of: audio)
        let transfers = transfers
        let tracks = (video + [audio]).map { file in
            LiveTrack(file: file, broadcast: broadcast, clock: clock) { segment in
                transfers.withLock {
                    $0.bytes += segment.bytes
                    $0.seconds += segment.seconds
                }
            }
        }
        server = LoopbackHTTPServer { request, connection in
            await Self.respond(
                to: request, on: connection, multivariantPlaylist: playlist, tracks: tracks, broadcast: broadcast)
        }
    }

    /// Starts the server; returns the item that plays its stream, nil when it can't listen.
    func startItem() async -> AVPlayerItem? {
        guard await server.start() else { return nil }
        return (server.address?.appending(path: "multivariant.m3u8")).map { AVPlayerItem(url: $0) }
    }

    func stop() { server.stop() }

    private static func respond(
        to request: LoopbackHTTPRequest, on connection: NWConnection, multivariantPlaylist: String,
        tracks: [LiveTrack], broadcast: LiveBroadcast
    ) async {
        defer { connection.finish() }
        do {
            switch TrackServerPath(request.path) {
            case .multivariant:
                try await connection.send(Data(multivariantPlaylist.utf8), as: TrackServer.playlistType)
            case .playlist(let track) where tracks.indices.contains(track):
                try await connection.send(Data(await broadcast.playlist().utf8), as: TrackServer.playlistType)
            case .initSegment(let track) where tracks.indices.contains(track):
                try await connection.send(try await tracks[track].initSegment(), as: StreamTrack.contentType)
            case .segment(let track, let number) where tracks.indices.contains(track):
                guard let piece = await broadcast.piece(number) else { fallthrough }
                try await tracks[track].pass(on: piece, to: connection)
            default:
                try await connection.send(Data(LoopbackHTTPResponse.notFound.utf8))
            }
        } catch {
            guard !Task.isCancelled else { return }
            liveLog.error("\(request.path, privacy: .public): \(String(describing: error), privacy: .public)")
            // A segment that merely stops counts as a whole one; one that goes on with nonsense doesn't.
            let answer = error is BrokenOff ? "broken off\r\n" : TrackServer.refusal(for: error)
            try? await connection.send(Data(answer.utf8))
        }
    }

    /// A segment stopped after AVPlayer had got some of it.
    fileprivate struct BrokenOff: Error {
        let reason: any Error
    }
}

/// How far the stream has got, for all its tracks.
private actor LiveBroadcast {
    private var timeline: LiveTimeline
    private let file: SABRFile
    /// The running request, so that the tracks' playlists share it.
    private var refresh: Task<Void, Never>?

    init(_ timeline: LiveTimeline, of file: SABRFile) {
        self.timeline = timeline
        self.file = file
    }

    var newest: SABRStream.Piece { timeline.newest }

    func piece(_ number: Int) -> SABRStream.Piece? { timeline.piece(number) }

    /// The one from before when YouTube doesn't answer: AVPlayer asks again.
    func playlist() async -> String {
        let refresh = refresh ?? Task { await advance() }
        self.refresh = refresh
        await refresh.value
        return timeline.playlist
    }

    private func advance() async {
        defer { refresh = nil }
        do {
            timeline.advance(to: try await file.liveHead())
        } catch {
            liveLog.error("no news of the stream: \(String(describing: error), privacy: .public)")
        }
    }
}

private struct LiveTrack: Sendable {
    let file: SABRFile
    let broadcast: LiveBroadcast
    let clock: PlaybackClock
    let count: @Sendable (Transferred) -> Void

    func initSegment() async throws -> Data { try await file.liveInitSegment(from: await broadcast.newest) }

    func pass(on piece: SABRStream.Piece, to connection: NWConnection) async throws {
        var start = LiveSegmentStart()
        var headerIsOut = false
        var firstBytesCame: ContinuousClock.Instant?
        var transferred = Transferred()
        defer { count(transferred) }
        do {
            try await file.deliver(piece) { bytes in
                let now = clock.now()
                if let firstBytesCame {
                    transferred.bytes += Int64(bytes.count)
                    transferred.seconds = firstBytesCame.duration(to: now) / .seconds(1)
                } else {
                    firstBytesCame = now
                }
                let media = start.media(in: bytes)
                guard !media.isEmpty else { return }
                if !headerIsOut {
                    let header = LoopbackHTTPResponse.chunkedHeader(contentType: StreamTrack.contentType)
                    try await connection.send(Data(header.utf8))
                    headerIsOut = true
                }
                try await connection.send(LoopbackHTTPResponse.chunk(media))
            }
            try await connection.send(LoopbackHTTPResponse.chunk(Data()))
        } catch {
            throw headerIsOut ? LiveServer.BrokenOff(reason: error) : error
        }
    }
}

extension SABRFile {
    func liveHead() async throws -> SABRStream.LiveHead {
        let answer = try await deliver(.liveHead) { _ in }
        guard !answer.asksForAttestation else { throw StreamUnavailable("the stream would stop after a minute") }
        guard let head = answer.liveHead else { throw answer.refusal }
        return head
    }

    /// What describes the file's track, from the start of `piece`. The rest of it isn't loaded.
    fileprivate func liveInitSegment(from piece: SABRStream.Piece) async throws -> Data {
        struct Found: Error {}
        var start = LiveSegmentStart()
        do {
            try await deliver(piece) { bytes in
                _ = start.media(in: bytes)
                if start.initSegment != nil { throw Found() }
            }
        } catch is Found {}
        guard let initSegment = start.initSegment else { throw URLError(.cannotDecodeContentData) }
        return initSegment
    }

    fileprivate func liveVariant(uri: String) -> DASHToHLS.Variant {
        let description = format.description
        return DASHToHLS.Variant(
            uri: uri, codecs: DASHToHLS.codecs(fromMimeType: description.mimeType) ?? "", width: description.width,
            height: description.height, frameRate: Double(description.fps), peakBitrate: description.bitrate ?? 0,
            averageBitrate: description.bitrate ?? 0)
    }
}

extension NWConnection {
    fileprivate func send(_ body: Data, as contentType: String) async throws {
        let header = LoopbackHTTPResponse.header(for: .full, length: body.count, contentType: contentType)
        try await send(Data(header.utf8) + body)
    }
}
