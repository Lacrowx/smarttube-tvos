import AVFoundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

// MARK: - Playing what a route prepares

extension PlaybackViewModel {
    var routeContext: RouteContext {
        RouteContext(settings: settings, environment: environment, preloadCache: preloadCache)
    }

    /// Plays `route`'s stream for the load: true once it plays and the load's second phase has begun.
    func play(_ route: any StreamRoute, for load: PlaybackSession) async -> Bool {
        let label = route.route.description
        do {
            let stream = try await route.prepare(for: load, in: routeContext)
            let outcome = await install(stream, for: load)
            switch outcome {
            case .ready:
                loadedItemBecameReady(stream.item, for: load, label: label)
                guard await didStartPlayback(stream.item, for: load, info: stream.info, route: stream.route) else {
                    return false
                }
                startQualityPrefetch(for: load, info: stream.info)
                return true
            case .failed, .timedOut:
                logFailure(outcome, label: label, in: load)
            case .superseded:
                break
            }
        } catch {
            // A cancelled request's error says nothing about the stream.
            guard !Task.isCancelled else { return false }
            let isExpected = error is StreamUnavailable
            load.logStep("\(isExpected ? "⚠️" : "❌") [\(label)] \(error)", failed: !isExpected)
        }
        if !Task.isCancelled, case .attempt(let attempt) = route.route.stream {
            HLSManifestCache.shared.invalidate(for: load.video.id, source: attempt.manifestCacheSource)
        }
        return false
    }

    /// Puts the stream's item in the player, with its answer, captions and quality menu in the load,
    /// and waits for what becomes of it.
    private func install(_ stream: PreparedStream, for load: PlaybackSession) async -> InstallOutcome {
        guard isCurrentLoad(load) else { return .superseded }
        load.playerInfo = stream.info
        load.quality.availableFormats = stream.formats
        if let hls = stream.hls { load.quality.adopt(hls) }
        load.captions.availableCaptions = stream.info.captionTracks
        autoApplyCaptionPreference(tracks: stream.info.captionTracks, to: load)
        load.lastAttemptedStreamURL = stream.url
        return await install(stream.item, for: load, startupBuffer: 0.5)
    }
}
