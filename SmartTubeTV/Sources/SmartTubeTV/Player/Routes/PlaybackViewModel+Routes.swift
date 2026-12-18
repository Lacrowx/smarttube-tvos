import AVFoundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

// MARK: - Playing what a route prepares

extension PlaybackViewModel {
    var routeContext: RouteContext {
        RouteContext(settings: settings, environment: environment, preloadCache: preloadCache)
    }

    /// Plays the first stream of `plan` that works: true once it plays.
    func play(_ plan: StreamPlan, for load: PlaybackSession) async -> Bool {
        for reason in plan.leftOut { load.logStep("left out — \(reason)") }
        for route in plan.routes {
            guard !Task.isCancelled else { return false }
            if await play(route, for: load) { return true }
        }
        return false
    }

    /// What the choice of a stream for the load depends on.
    func planConditions(for load: PlaybackSession) -> StreamPlan.Conditions {
        StreamPlan.Conditions(
            maximumHeight: load.quality.effectiveQuality(preferred: settings.preferredQuality).maxHeight,
            compositionHeight: settings.preferredQuality.maxHeight ?? Self.displayMaxVideoHeight(),
            allowsHDR: AVPlayer.eligibleForHDRPlayback,
            decodesAV1: environment.decoders.av1() && !Self.forcesWebMRemux,
            minimumUHDHeight: load.blockedWithoutHLS ? 0 : 1081)
    }

    /// Plays `route`'s stream for the load: true once it plays and the load's second phase has begun.
    func play(_ route: any StreamRoute, for load: PlaybackSession) async -> Bool {
        let label = route.route.description
        do {
            let stream = try await route.prepare(for: load, in: routeContext)
            let resumePosition = load.savedPositionToRestore
            let outcome = await install(stream, for: load)
            switch outcome {
            case .ready:
                // The heights of such a stream play only in its own item, so a failed one offers none.
                if stream.route.capsQualityInPlace { load.quality.availableFormats = stream.formats }
                loadedItemBecameReady(stream.item, for: load, label: label)
                guard await didStartPlayback(stream.item, for: load, info: stream.info, route: stream.route) else {
                    return false
                }
                startQualityPrefetch(for: load, info: stream.info)
                return true
            case .failed, .timedOut:
                logFailure(outcome, label: label, in: load)
                load.stream = nil
                if stream.hls != nil, case .attempt(let attempt) = stream.route.stream {
                    HLSManifestCache.shared.invalidate(for: load.video.id, source: attempt.manifestCacheSource)
                }
            case .superseded:
                if load.stream !== stream { stream.helper?.stop() }
            }
            if stream.startsAtResumePosition { load.savedPositionToRestore = resumePosition }
        } catch {
            // A cancelled request's error says nothing about the stream.
            guard !Task.isCancelled else { return false }
            let isExpected = error is StreamUnavailable
            load.logStep("\(isExpected ? "⚠️" : "❌") [\(label)] \(error)", failed: !isExpected)
        }
        return false
    }

    /// Puts the stream's item in the player, with its answer, captions and quality menu in the load,
    /// and waits for what becomes of it.
    private func install(_ stream: PreparedStream, for load: PlaybackSession) async -> InstallOutcome {
        await install(stream.item, for: load, startupBuffer: 0.5) {
            load.stream = stream
            load.playerInfo = stream.info
            if stream.startsAtResumePosition { load.savedPositionToRestore = nil }
            if !stream.route.capsQualityInPlace { load.quality.availableFormats = stream.formats }
            if let hls = stream.hls {
                if !hls.variants.isEmpty { load.quality.hlsVariantURLs = hls.variants }
                load.quality.selectEffectiveFormat(preferred: settings.preferredQuality)
            }
            load.captions.availableCaptions = stream.info.captionTracks
            autoApplyCaptionPreference(tracks: stream.info.captionTracks, to: load)
            load.lastAttemptedStreamURL = stream.url
        }
    }
}
