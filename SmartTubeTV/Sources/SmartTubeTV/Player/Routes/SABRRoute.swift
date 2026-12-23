import AVFoundation
import SmartTubeCore

/// A client's files over `SABRStream`, for when none of the streams with an address plays. `TrackServer` makes an
/// HLS stream of them, with every height as a variant.
struct SABRRoute: StreamRoute {
    var route: PlaybackRoute { PlaybackRoute(.sabr(source)) }
    let info: PlayerInfo
    private let source: SABRSource
    private let stream: SABRStream
    let ladder: [VideoFormat]
    private let audio: VideoFormat
    private let surroundSound: SABRSurroundSound?

    /// Nil when the answer has no such stream, or no file to play.
    init?(
        _ info: PlayerInfo, from source: SABRSource, codecs: [AppSettings.TVVideoCodec],
        conditions: StreamPlan.Conditions, surroundSound: SABRSurroundSound? = nil
    ) {
        let ladder = Self.ladder(of: info, codecs: codecs, conditions: conditions)
        // Its own surround sound comes as `surroundSound` too, so that stereo is left when it fails.
        var conditions = conditions
        conditions.audioChannels = 2
        guard let stream = info.sabr, !ladder.isEmpty, let audio = conditions.audio(of: info) else { return nil }
        self.source = source
        self.info = info
        self.stream = stream
        self.ladder = ladder
        self.audio = audio
        self.surroundSound = surroundSound
    }

    /// The files of the codec that reaches highest, of several the first in `codecs`. AV1 also counts for the VP9
    /// setting: some clients have 4K in nothing else.
    private static func ladder(
        of info: PlayerInfo, codecs: [AppSettings.TVVideoCodec], conditions: StreamPlan.Conditions
    ) -> [VideoFormat] {
        let (height, allowsHDR) = (conditions.maximumHeight, conditions.allowsHDR)
        let av1: [AppSettings.TVVideoCodec] = conditions.decodesAV1 && !codecs.isEmpty ? [.av1] : []
        let ladders = (codecs + av1 + [.h264]).flatMap { codec in
            switch codec {
            case .av1: [info.av1VideoLadder(maximumHeight: height, allowsHDR: allowsHDR)]
            case .vp9:
                (allowsHDR ? [true, false] : [false]).map { info.vp9VideoLadder(hdr: $0, maximumHeight: height) }
            case .h264: [info.h264VideoLadder(maximumHeight: height)]
            }
        }
        return ladders.reduce([]) { $1.first?.height ?? 0 > $0.first?.height ?? 0 ? $1 : $0 }
    }

    func prepare(for load: PlaybackSession, in context: RouteContext) async throws -> PreparedStream {
        let overIPv4 = await context.api.playsOnlyOverIPv4(stream.url)
        let (http, clock) = (context.environment.http, context.environment.clock)
        func files(of formats: [VideoFormat]) -> [SABRFile] {
            formats.compactMap { format in
                stream.formats.first { $0.description.id == format.id }
                    .map { SABRFile(stream: stream, format: $0, http: http, overIPv4: overIPv4) }
            }
        }
        let audioFile = files(of: [audio]).first
        async let anyAudioTrack = Self.loaded(within: clock) { try await audioFile?.audioTrack() }
        let (video, audioTrack): ([VideoTrack], StreamTrack?)
        do {
            video = try await Self.videoTracks(of: files(of: ladder), clock: clock)
            audioTrack = try await anyAudioTrack
        } catch SABRAnswer.Refusal.attestationRequired {
            throw StreamUnavailable("the stream would stop after a minute")
        }
        guard !video.isEmpty else { throw StreamUnavailable("no index of any of the \(ladder.count) video files") }
        let surround = await surroundSound?.track(insteadOf: audio)
        guard let sound = surround.map({ ($0.format, $0.track) }) ?? audioTrack.map({ (audio, $0) }) else {
            throw StreamUnavailable("no index of the audio")
        }
        let route = PlaybackRoute(.sabr(source, surroundSound: surround?.source))
        load.logStep("[\(route)] tracks=\(video.map { "\($0.height)p \($0.track.codecs)" })")
        // The playlist starts at the resume position (EXT-X-START).
        let server = TrackServer(
            video: video, audio: sound.1, audioChannels: sound.0.audioChannels,
            startSeconds: load.savedPositionToRestore, loadsOverIPv4: overIPv4)
        guard let playlist = await server.start() else { throw StreamUnavailable("server could not start") }
        return PreparedStream(
            item: AVPlayerItem(url: playlist), route: route, info: info, url: stream.url,
            formats: video.map(\.format), audio: sound.0, helper: server, startsAtResumePosition: true)
    }

    /// `track`, or nil when it doesn't come in time or can't be read. Throws only what stops the whole stream.
    private static func loaded<Track: Sendable>(
        within clock: PlaybackClock, _ track: @escaping @Sendable () async throws -> Track?
    ) async throws -> Track? {
        do {
            return try await clock.within(PlaybackTuning.sabrHeaderDeadline, track)
        } catch  where error as? SABRAnswer.Refusal != .attestationRequired {
            return nil
        }
    }

    /// The tracks of the files whose header came in time and could be read, the highest first.
    private static func videoTracks(of files: [SABRFile], clock: PlaybackClock) async throws -> [VideoTrack] {
        try await withThrowingTaskGroup(of: VideoTrack?.self) { group in
            for file in files {
                group.addTask { try await loaded(within: clock) { try await file.videoTrack() } }
            }
            var tracks: [VideoTrack] = []
            for try await case let track? in group { tracks.append(track) }
            return tracks.sorted { $0.height > $1.height }
        }
    }
}
