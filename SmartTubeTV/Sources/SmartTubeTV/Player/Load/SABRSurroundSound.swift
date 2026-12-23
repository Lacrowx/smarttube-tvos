import SmartTubeCore

// MARK: - Surround sound beside a SABR picture
//
// The clients whose SABR streams have the picture list stereo sound only. The surround sound is another client's
// file, so the local server plays it beside their picture. It never costs the video: without it, or when it is
// late, the picture's own sound plays.

/// Who has the video's surround sound.
enum SurroundSoundSource: String, CaseIterable, Sendable {
    /// Without a sign-in, but not for every video.
    case androidGoogleApp
    case tvSignIn = "TVSignIn"
}

struct SurroundSoundTrack: Sendable {
    let source: SurroundSoundSource
    let format: VideoFormat
    let track: StreamTrack
}

/// The search for the surround sound of one video, which runs while the picture's clients are asked.
@MainActor
final class SABRSurroundSound {
    private let search: Task<SurroundSoundTrack?, Never>
    private let clock: PlaybackClock
    /// A stream got the track.
    private(set) var isInUse = false

    init(_ search: Task<SurroundSoundTrack?, Never>, clock: PlaybackClock) {
        self.search = search
        self.clock = clock
    }

    /// The track to play instead of `own`, the picture's sound; nil when there is none in the same language or it
    /// isn't there in time.
    func track(insteadOf own: VideoFormat) async -> SurroundSoundTrack? {
        guard let found = await clock.value(of: search, within: PlaybackTuning.surroundSoundDeadline) else {
            // The picture's next client doesn't wait again.
            search.cancel()
            return nil
        }
        guard let found, found.format.isInLanguage(of: own) else { return nil }
        isInUse = true
        return found
    }

    func cancel() { search.cancel() }
}

extension VideoFormat {
    /// Whether two clients' audio files have the same language. Not every client names it, or lists the dubs: then
    /// both have to be the original.
    fileprivate func isInLanguage(of other: VideoFormat) -> Bool {
        if let audioLanguage, let language = other.audioLanguage { return audioLanguage == language }
        return isOriginalAudio != false && other.isOriginalAudio != false
    }
}

extension PlaybackViewModel {
    /// Starts looking for the video's surround sound; nil when the output plays none, or it kept failing.
    func sabrSurroundSound(for load: PlaybackSession) -> SABRSurroundSound? {
        guard audioChannels > 2, !load.failures.refusesSurroundSound else { return nil }
        // One that failed mid-play is asked again only when the other has nothing.
        let failed = load.failures.surroundSoundSource
        let sources =
            SurroundSoundSource.allCases.filter { $0 != failed } + SurroundSoundSource.allCases.filter { $0 == failed }
        let search = Task { () -> SurroundSoundTrack? in
            for source in sources where !Task.isCancelled {
                switch await surroundSound(from: source, for: load) {
                case .found(let track):
                    load.logStep("[surround] \(source.rawValue): \(track.format.audioChannels ?? 0) channels")
                    return track
                case .stereoOnly:
                    load.blockLosses.refused.remove(.surroundSound)
                    load.logStep("[surround] \(source.rawValue): the video is in stereo")
                    return nil
                case .noAnswer: load.logStep("[surround] \(source.rawValue): no answer, or its file doesn't load")
                }
            }
            return nil
        }
        return SABRSurroundSound(search, clock: environment.clock)
    }

    /// The surround sound in the TV sign-in's own SABR answer `info`; nil when the output plays none.
    func sabrSurroundSound(of info: PlayerInfo, for load: PlaybackSession) -> SABRSurroundSound? {
        guard audioChannels > 2 else { return nil }
        let search = Task { () -> SurroundSoundTrack? in
            guard case .found(let track) = await surroundSound(in: info, from: .tvSignIn, for: load) else { return nil }
            return track
        }
        return SABRSurroundSound(search, clock: environment.clock)
    }

    private enum SurroundSoundResult {
        case found(SurroundSoundTrack)
        case stereoOnly
        /// Says nothing about the video, so the next source is asked.
        case noAnswer
    }

    private func surroundSound(
        from source: SurroundSoundSource, for load: PlaybackSession
    ) async -> SurroundSoundResult {
        let info: PlayerInfo
        switch source {
        case .androidGoogleApp:
            do {
                info = try await api.fetchSABRInfo(videoId: load.video.id, client: .androidGoogleApp)
            } catch {
                if case APIError.ipBlocked = error { load.blockLosses.refused.insert(.surroundSound) }
                return .noAnswer
            }
        case .tvSignIn:
            guard hasAuthToken else { return .noAnswer }
            // The streams with addresses need the same answer, should they have to play.
            let fetch = load.surroundSoundFetch ?? surroundSoundFetch(for: load)
            load.surroundSoundFetch = fetch
            let found = await fetch.value
            let answer = if let found { found } else { await fetchSurroundSoundWithTVSignIn(videoId: load.video.id) }
            switch answer {
            case .surround(let answer): info = answer
            case .stereo: return .stereoOnly
            case .failed:
                guard !signInWasRefused, let answer = try? await sabrInfoWithTVSignIn(videoId: load.video.id)
                else { return .noAnswer }
                info = answer
            }
        }
        return await surroundSound(in: info, from: source, for: load)
    }

    private func surroundSound(
        in info: PlayerInfo, from source: SurroundSoundSource, for load: PlaybackSession
    ) async -> SurroundSoundResult {
        guard let format = planConditions(for: load).audio(of: info), (format.audioChannels ?? 2) > 2 else {
            return .stereoOnly
        }
        return await track(of: format, in: info, from: source).map {
            .found(SurroundSoundTrack(source: source, format: format, track: $0))
        } ?? .noAnswer
    }

    /// The file `format` over SABR and by its address, whichever of them work.
    private func track(
        of format: VideoFormat, in info: PlayerInfo, from source: SurroundSoundSource
    ) async -> StreamTrack? {
        guard let codecs = DASHToHLS.codecs(fromMimeType: format.mimeType) else { return nil }
        let http = environment.http
        var overSABR: SABRFile?
        if let stream = info.sabr, let file = stream.formats.first(where: { $0.description.id == format.id }) {
            overSABR = SABRFile(
                stream: stream, format: file, http: http, overIPv4: await api.playsOnlyOverIPv4(stream.url),
                hasAlternative: format.url != nil)
        }
        var byAddress: StreamFile?
        if let url = format.url {
            byAddress = StreamFile(
                url: url, userAgent: source.userAgent, http: http, overIPv4: await api.playsOnlyOverIPv4(url))
        }
        var start = try? await overSABR?.header()
        if start == nil {
            // No answer, or the stream would stop after a minute.
            overSABR = nil
            start = await byAddress?.mp4Start()
        } else {
            byAddress?.deadline = PlaybackTuning.alternativeDeadline
        }
        guard let start, let index = DASHSegmentIndex.parse(start) else { return nil }
        let places: [(any SegmentSource)?] = [
            overSABR?.segments(of: index), byAddress.map { FileSegments(file: $0, index: index) },
        ]
        return StreamTrack(
            segments: AlternativeSegments(places.compactMap(\.self)), initSegment: start.prefix(Int(index.initLength)),
            index: index, codecs: codecs)
    }
}

extension SurroundSoundSource {
    /// Its files are signed for it.
    fileprivate var userAgent: String {
        switch self {
        case .androidGoogleApp: InnerTubeClients.AndroidGoogleApp.userAgent
        case .tvSignIn: InnerTubeClients.MWEB.userAgent
        }
    }
}
