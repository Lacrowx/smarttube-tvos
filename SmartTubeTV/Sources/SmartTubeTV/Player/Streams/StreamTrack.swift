import Foundation
import SmartTubeCore

/// One file of a video as `TrackServer` puts it into its HLS stream.
struct StreamTrack: Sendable {
    /// Every segment is MP4 by the time AVPlayer gets it.
    static let contentType = "video/mp4"

    let codecs: String
    let peakBitrate: Int
    let averageBitrate: Int
    /// Its media playlist.
    let playlist: String
    /// Nil where the playlist leads AVPlayer to the file itself.
    let segments: Segments?

    struct Segments: Sendable {
        let initSegment: Data
        /// How many bytes each has as MP4.
        let lengths: [Int]
        let source: any SegmentSource
        /// The file's index when it is WebM, which has to be rewrapped.
        var webM: WebMIndex?

        /// Passes on a segment as MP4 while it arrives.
        func deliver(_ number: Int, to receive: (Data) async throws -> Void) async throws {
            guard let webM else { return try await source.deliver(number, to: receive) }
            var rewrapper = WebMRewrapper(webM.segments[number], number: number, of: webM, length: lengths[number])
            try await source.deliver(number) { bytes in
                let rewrapped = rewrapper.fragments(from: bytes)
                if !rewrapped.isEmpty { try await receive(rewrapped) }
            }
            guard let last = rewrapper.lastFragment() else { throw URLError(.cannotDecodeContentData) }
            try await receive(last)
        }
    }
}

/// Where the segments of a track come from.
protocol SegmentSource: Sendable {
    /// How many bytes each segment has here.
    var lengths: [Int] { get }
    /// Passes on the bytes of a segment, counted from 0, while they arrive. Returns once it was whole.
    func deliver(_ number: Int, to receive: (Data) async throws -> Void) async throws
}

/// One quality of the video.
struct VideoTrack: Sendable {
    let format: VideoFormat
    let width: Int
    let height: Int
    let frameRate: Double
    let track: StreamTrack

    func variant(uri: String) -> DASHToHLS.Variant {
        DASHToHLS.Variant(
            uri: uri, codecs: track.codecs, width: width, height: height, frameRate: frameRate,
            peakBitrate: track.peakBitrate, averageBitrate: track.averageBitrate)
    }
}

// MARK: - From a file's index

extension StreamTrack {
    /// An MP4 file AVPlayer loads itself.
    init(file url: URL, index: DASHSegmentIndex, codecs: String) {
        self.init(
            codecs: codecs, peakBitrate: index.peakBitrate, averageBitrate: index.averageBitrate,
            playlist: DASHToHLS.mediaPlaylist(url: StreamHosts.shared.reroute(url), index: index), segments: nil)
    }

    /// An MP4 file whose segments the app loads for AVPlayer.
    init(segmentsOf file: StreamFile, start: Data, index: DASHSegmentIndex, codecs: String) {
        self.init(
            segments: FileSegments(file: file, index: index), initSegment: start.prefix(Int(index.initLength)),
            index: index, codecs: codecs)
    }

    /// The track for scrub previews, as `TrackServer`'s number `track`.
    func keyframesOnly(ofTrack track: Int) -> StreamTrack {
        StreamTrack(
            codecs: codecs, peakBitrate: peakBitrate, averageBitrate: averageBitrate,
            playlist: TrackServerPlaylists.keyframesOnly(
                playlist, segmentsAt: PreviewSegmentLoader.base(ofTrack: track)), segments: segments)
    }

    /// An MP4 file whose segments have no address of their own.
    init(segments source: any SegmentSource, initSegment: Data, index: DASHSegmentIndex, codecs: String) {
        self.init(
            codecs: codecs, peakBitrate: index.peakBitrate, averageBitrate: index.averageBitrate,
            playlist: TrackServerPlaylists.media(durations: index.segments.map(\.duration)),
            segments: Segments(initSegment: initSegment, lengths: source.lengths, source: source))
    }
}

extension StreamFile {
    /// The track of an MP4 file; nil when its index can't be read.
    /// - Parameter throughTheApp: AVPlayer doesn't get the file's address. Over IPv4 it never does.
    func mp4Track(of format: VideoFormat, throughTheApp: Bool = false) async -> StreamTrack? {
        await indexedTrack(of: format, throughTheApp: throughTheApp)?.track
    }

    func mp4VideoTrack(of format: VideoFormat) async -> VideoTrack? {
        guard let (track, index) = await indexedTrack(of: format, throughTheApp: false) else { return nil }
        return VideoTrack(
            format: format, width: format.width > 0 ? format.width : format.height * 16 / 9, height: format.height,
            frameRate: DASHToHLS.frameRate(declared: format.fps, exact: index.frameRate), track: track)
    }

    private func indexedTrack(
        of format: VideoFormat, throughTheApp: Bool
    ) async -> (track: StreamTrack, index: DASHSegmentIndex)? {
        guard let codecs = DASHToHLS.codecs(fromMimeType: format.mimeType), let start = await mp4Start(),
            let index = DASHSegmentIndex.parse(start)
        else { return nil }
        var file = self
        file.deadline = PlaybackTuning.fileRequestDeadline
        file.reroutes = true
        let track =
            throughTheApp || overIPv4
            ? StreamTrack(segmentsOf: file, start: start, index: index, codecs: codecs)
            : StreamTrack(file: url, index: index, codecs: codecs)
        return (track, index)
    }
}

extension VideoTrack {
    /// A VP9 file in WebM, rewrapped as MP4: AVPlayer can't read WebM.
    init(webM index: WebMIndex, format: VideoFormat, hdr: Bool, segments: any SegmentSource) {
        let configuration = VP9Configuration(index: index, hdr: hdr)
        let durations = index.segments.map(\.durationSeconds)
        let average = format.bitrate ?? 0
        let sized = zip(segments.lengths, durations).map { (bytes: Int64($0), seconds: $1) }
        let peak = DASHToHLS.peakBitrate(segments: sized, targetDuration: DASHToHLS.targetDuration(durations))
        let initSegment = FragmentedMP4.vp9InitSegment(
            width: index.width, height: index.height, configuration: configuration)
        self.init(
            format: format, width: index.width, height: index.height,
            frameRate: DASHToHLS.frameRate(declared: max(format.fps, 1), exact: index.frameRate),
            track: StreamTrack(
                codecs: configuration.codecString, peakBitrate: max(peak, average),
                averageBitrate: average > 0 ? average : peak * 6 / 10,
                playlist: TrackServerPlaylists.media(durations: durations),
                segments: StreamTrack.Segments(
                    initSegment: Data(initSegment),
                    lengths: zip(index.segments, segments.lengths).map { WebMRewrapper.length(of: $0, bytes: $1) },
                    source: segments, webM: index)))
    }
}
