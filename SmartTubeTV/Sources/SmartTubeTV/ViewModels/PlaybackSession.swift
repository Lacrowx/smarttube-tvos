import Foundation
import Observation
import SmartTubeCore

/// The state of one `load()`: replaced as a whole by the next load, so nothing a load sets
/// survives into the next one by a missed reset. `stop()` cancels its tasks; the same-video
/// re-open of a parked item keeps it under a new generation.
@MainActor
@Observable
final class PlaybackSession {
    /// Which load this is (see `PlaybackViewModel+LoadGeneration.swift`); one more than the
    /// session it replaced.
    @ObservationIgnored var generation: Int
    /// What plays the video (`PlaybackRoute`); nil until a route's item starts.
    var route: PlaybackRoute?

    // MARK: Answers

    /// The VisionOS player request for the tvOS VP9/AV1 path, started at the top of
    /// `loadAsync` so it runs alongside the regular request. Shared by the AV1 and VP9 attempts.
    @ObservationIgnored var tvCodecInfoFetch: (videoId: String, task: Task<Result<PlayerInfo, any Error>, Never>)?
    /// The TV sign-in's Samsung TV formats for one video after a network block (nil inside: the
    /// request failed), so the AV1 and VP9 paths share one request.
    @ObservationIgnored var tvSignInAdaptive: (videoId: String, info: PlayerInfo?)?
    /// After a network block the video came through the TV sign-in's Samsung TV request, which
    /// has no HLS stream: only the AV1 byte-range and VP9 WebM paths can play it, at any height.
    @ObservationIgnored var blockedWithoutHLS = false
    /// What the preload cache held for the video loading now, for Phase 2 on any route.
    @ObservationIgnored var prefetched: (videoId: String, data: CachedVideoData)?
    /// The tracking URLs of the video loading now (cached, or the account-bound request), kept
    /// for the stream routes that start the second loading phase themselves.
    @ObservationIgnored var trackingInputs: TrackingInputs?
    /// The load (generation and video) Phase 2 was last started for: once per load.
    @ObservationIgnored var phase2Load: (generation: Int, videoId: String)?

    // MARK: Tasks

    /// The load itself (`loadAsync`).
    @ObservationIgnored var loadTask: Task<Void, Never>?
    /// The fallback cascade or a reload; cancelled by a retry, a new load or `stop()`.
    @ObservationIgnored var exhaustiveRetryTask: Task<Void, Never>?
    /// The AndroidVR upgrade after the Android progressive file started.
    @ObservationIgnored var backgroundUpgradeTask: Task<Void, Never>?
    /// The second loading phase: related videos, end cards, tracking URLs, neighbour prefetch.
    @ObservationIgnored var phase2Task: Task<Void, Never>?
    /// Fetches AndroidVR's answer after the progressive file started, or pre-warms the tracks
    /// of the preferred quality.
    @ObservationIgnored var prefetchTask: Task<Void, Never>?

    init(generation: Int = 0) {
        self.generation = generation
    }

    /// Cancels every task this load started.
    func cancelTasks() {
        for task in [loadTask, exhaustiveRetryTask, backgroundUpgradeTask, phase2Task, prefetchTask] {
            task?.cancel()
        }
    }
}
