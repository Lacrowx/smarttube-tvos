import AVFoundation
import SmartTubeCore

/// A client's files over `SABRStream`. `TrackServer` makes an HLS stream of them, with every height as a variant.
struct SABRRoute: StreamRoute {
    var route: PlaybackRoute { PlaybackRoute(.sabr(source)) }
    let info: PlayerInfo
    private let source: SABRSource
    private let stream: SABRStream
    let ladder: [VideoFormat]
    private let audio: VideoFormat
    /// The sound in every language of a video with several.
    private let languages: [VideoFormat]
    private let previews: VideoFormat?
    private let surroundSound: SABRSurroundSound?

    /// Nil when the answer has no such stream, or no file to play.
    init?(
        _ info: PlayerInfo, from source: SABRSource, codecs: [AppSettings.TVVideoCodec],
        conditions: StreamPlan.Conditions, surroundSound: SABRSurroundSound? = nil
    ) {
        // A live WebM file has no index, without which its segments can't be rewrapped.
        let ladder =
            info.sabr?.liveSegmentMs == nil
            ? Self.ladder(of: info, codecs: codecs, conditions: conditions)
            : info.h264VideoLadder(maximumHeight: conditions.maximumHeight)
        // Its own surround sound comes as `surroundSound` too, so that stereo is left when it fails.
        var conditions = conditions
        conditions.audioChannels = 2
        guard let stream = info.sabr, !ladder.isEmpty, let audio = conditions.audio(of: info) else { return nil }
        self.source = source
        self.info = info.onlySABR
        self.stream = stream
        self.ladder = ladder
        self.audio = audio
        languages = info.audioFormatsByLanguage
        previews = ScrubPreviews.source(among: info.formats, needsAddress: false)
        // It is there in one language only, and the language menu goes before it.
        self.surroundSound = languages.isEmpty ? surroundSound : nil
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
        stream.move(to: StreamHosts.shared.reroute(stream.url))
        let overIPv4 = await context.api.playsOnlyOverIPv4(stream.url)
        let http = context.environment.http
        func file(of format: VideoFormat) -> SABRFile? {
            stream.formats.first { $0.description.id == format.id }
                .map { SABRFile(stream: stream, format: $0, http: http, overIPv4: overIPv4) }
        }
        let audioFile = file(of: audio)
        if let segmentMs = stream.liveSegmentMs, let audioFile {
            return try await prepareLive(ladder.compactMap(file), with: audioFile, segmentMs: segmentMs, for: load)
        }
        async let anyAudioTrack = Self.loaded { try await audioFile?.mp4Track() }
        let (video, audioTrack): ([VideoTrack], StreamTrack?)
        do {
            video = try await Self.videoTracks(of: ladder.compactMap(file))
            audioTrack = try await anyAudioTrack.get()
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
            video: video,
            audio: TrackServer.Audio(
                sound.1, channels: sound.0.audioChannels,
                renditions: languages.compactMap { format in
                    file(of: format).map { file in
                        TrackServer.Audio.Rendition(
                            language: format.audioLanguage, isOriginal: format.isOriginalAudio == true,
                            track: format.id == audio.id ? LateTrack(sound.1) : LateTrack(of: file))
                    }
                }),
            previews: previews.flatMap { format in
                file(of: format).map { TrackServer.Previews(format: format, track: LateTrack(of: $0)) }
            },
            startSeconds: load.savedPositionToRestore, loadsOverIPv4: overIPv4)
        guard let item = await server.startItem() else { throw StreamUnavailable("server could not start") }
        return PreparedStream(
            item: item, route: route, info: info, url: stream.url,
            formats: video.map(\.format), audio: sound.0, helper: server, startsAtResumePosition: true)
    }

    private func prepareLive(
        _ video: [SABRFile], with audio: SABRFile, segmentMs: Int, for load: PlaybackSession
    ) async throws -> PreparedStream {
        let timeline = LiveTimeline(upTo: try await audio.liveHead(), segmentMs: segmentMs)
        load.logStep("[\(route)] live tracks=\(video.map { "\($0.format.description.height)p" })")
        let server = LiveServer(video: video, audio: audio, timeline: timeline)
        guard let item = await server.startItem() else { throw StreamUnavailable("server could not start") }
        return PreparedStream(
            item: item, route: route, info: info, url: stream.url, formats: video.map(\.format.description),
            audio: audio.format.description, helper: server)
    }

    /// `track`, or nil when it can't be read; the failure when it didn't come at all. Throws only what stops the whole
    /// stream.
    private static func loaded<Track: Sendable>(
        _ track: () async throws -> Track?
    ) async throws -> Result<Track?, any Error> {
        do {
            return .success(try await track())
        } catch URLError.timedOut {
            return .failure(URLError(.timedOut))
        } catch  where error as? SABRAnswer.Refusal != .attestationRequired {
            return .success(nil)
        }
    }

    /// The tracks of the files whose header came and could be read, the highest first. Throws when none came.
    private static func videoTracks(of files: [SABRFile]) async throws -> [VideoTrack] {
        try await withThrowingTaskGroup(of: Result<VideoTrack?, any Error>.self) { group in
            for file in files { group.addTask { try await loaded { try await file.videoTrack() } } }
            var tracks: [VideoTrack] = []
            var silence: (any Error)?
            for try await result in group {
                switch result {
                case .success(let track): if let track { tracks.append(track) }
                case .failure(let error): silence = error
                }
            }
            if tracks.isEmpty, let silence { throw silence }
            return tracks.sorted { $0.height > $1.height }
        }
    }
}

extension LateTrack {
    fileprivate convenience init(of file: SABRFile) { self.init { try? await file.mp4Track() } }
}
