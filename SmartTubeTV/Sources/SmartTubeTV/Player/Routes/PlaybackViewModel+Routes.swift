import AVFoundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

// MARK: - Playing what a route prepares

extension PlaybackViewModel {
    var routeContext: RouteContext {
        RouteContext(api: api, settings: settings, environment: environment, preloadCache: preloadCache)
    }

    /// Plays the first stream of `plan` that works, and returns once it plays.
    func play(_ plan: StreamPlan, for load: PlaybackSession) async -> StreamResult {
        for reason in plan.leftOut { load.logStep("left out — \(reason)") }
        var failure = StreamResult.fails
        for route in plan.routes {
            guard !Task.isCancelled else { return .fails }
            switch await play(route, for: load) {
            case .plays: return .plays
            case .staysSilent: failure = .staysSilent
            case .fails: break
            }
        }
        return failure
    }

    var decodesAV1: Bool { environment.decoders.av1() && !Self.forcesWebMRemux }

    /// What the choice of a stream for the load depends on.
    func planConditions(for load: PlaybackSession) -> StreamPlan.Conditions {
        let maximumHeight = load.quality.effectiveQuality(preferred: settings.preferredQuality).maxHeight
        return StreamPlan.Conditions(
            maximumHeight: maximumHeight,
            compositionHeight: maximumHeight ?? Self.displayMaxVideoHeight(),
            allowsHDR: AVPlayer.eligibleForHDRPlayback,
            decodesAV1: decodesAV1,
            minimumUHDHeight: load.signedInWithoutHLS ? 0 : 1081,
            audioChannels: audioChannels,
            audioLanguage: settings.preferredAudioLanguage)
    }

    /// Plays `route`'s stream for the load; returns once it plays and the load's second phase has begun.
    func play(_ route: any StreamRoute, for load: PlaybackSession) async -> StreamResult {
        let label = route.route.description
        var failure = StreamResult.fails
        do {
            let stream = try await route.prepare(for: load, in: routeContext)
            let resumePosition = load.savedPositionToRestore
            let before = ShownStream(of: load)
            let outcome = await install(stream.item, for: load, startupBuffer: 0.5) { adopt(stream, in: load) }
            switch outcome {
            case .ready:
                loadedItemBecameReady(stream.item, for: load, label: label)
                guard
                    await didStartPlayback(
                        stream.item, for: load, info: stream.info, route: stream.route, resumingAt: resumePosition)
                else { return .fails }
                startQualityPrefetch(for: load, info: stream.info)
                return .plays
            case .failed, .timedOut:
                if case .timedOut = outcome { failure = .staysSilent }
                logFailure(outcome, label: label, in: load)
                load.stream = nil
                show(before, in: load)
                if stream.hls != nil, case .attempt(let attempt) = stream.route.stream {
                    HLSManifestCache.shared.invalidate(for: load.video.id, source: attempt.manifestCacheSource)
                }
            case .superseded:
                if load.stream !== stream { stream.helper?.stop() }
            }
            if stream.startsAtResumePosition { load.savedPositionToRestore = resumePosition }
        } catch {
            // A cancelled request's error says nothing about the stream.
            guard !Task.isCancelled else { return .fails }
            if (error as? URLError)?.code == .timedOut { failure = .staysSilent }
            let isExpected = error is StreamUnavailable
            load.logStep("\(isExpected ? "⚠️" : "❌") [\(label)] \(error)", failed: !isExpected)
        }
        return failure
    }

    /// Has the load show `stream`, whose item the player gets: its answer, captions and quality menu.
    func adopt(_ stream: PreparedStream, in load: PlaybackSession) {
        load.stream = stream
        load.playerInfo = stream.info
        if stream.startsAtResumePosition { load.savedPositionToRestore = nil }
        load.quality.availableFormats = stream.formats
        if let hls = stream.hls {
            if !hls.variants.isEmpty { load.quality.hlsVariantURLs = hls.variants }
        }
        load.quality.selectEffectiveFormat(preferred: settings.preferredQuality)
        offerCaptions(stream.info.captionTracks, in: load)
        load.lastAttemptedStreamURL = stream.url
    }

    /// Gives the load back what it showed before a stream that didn't play: a quality pick or
    /// audio-only would otherwise use that stream's answer. The failed address stays, for the error log.
    private func show(_ shown: ShownStream, in load: PlaybackSession) {
        load.playerInfo = shown.info
        load.quality.availableFormats = shown.formats
        load.quality.hlsVariantURLs = shown.variants
        load.quality.selectedFormat = shown.selected
        offerCaptions(shown.captions, in: load)
    }

    /// Offers `tracks`, and turns on the one in the preferred language.
    func offerCaptions(_ tracks: [CaptionTrack], in load: PlaybackSession) {
        guard tracks != load.captions.availableCaptions else { return }
        load.captions.availableCaptions = tracks
        autoApplyCaptionPreference(tracks: tracks, to: load)
    }
}

/// What a load shows of its stream.
@MainActor
private struct ShownStream {
    let info: PlayerInfo?
    let formats: [VideoFormat]
    let variants: [Int: URL]
    let selected: VideoFormat?
    let captions: [CaptionTrack]

    init(of load: PlaybackSession) {
        info = load.playerInfo
        formats = load.quality.availableFormats
        variants = load.quality.hlsVariantURLs
        selected = load.quality.selectedFormat
        captions = load.captions.availableCaptions
    }
}
