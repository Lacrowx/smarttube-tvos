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
