@preconcurrency import AVFoundation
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

    // MARK: Progress

    /// What this load did so far (`PlaybackViewModel.logStep`).
    var timeline = LoadTimeline()

    /// When `load()` started this load (or re-opened the parked item): the start latency's origin.
    @ObservationIgnored var videoLoadStartedAt = Date()
    /// Elapsed ms from `load()` to the first `readyToPlay` (low-quality fast-start frame);
    /// 0 = not yet measured.
    @ObservationIgnored var timeToPlayMs = 0
    /// Elapsed ms from `load()` to the quality-ramp task firing (readyToPlay +
    /// `PlaybackTuning.fastStartRampDelay`); 0 = not yet measured.
    @ObservationIgnored var timeToHighQualityMs = 0
    /// Cache hit/miss summary set at load time (e.g. "pi:HIT").
    @ObservationIgnored var cacheStatusSummary = ""
    /// Fallback passes run (0 = no retry yet), set by `exhaustiveRetry`.
    @ObservationIgnored var retryAttempts = 0
    /// The last video stream URL handed to AVPlayer (primary or fallback).
    @ObservationIgnored var lastAttemptedStreamURL: URL?
    /// The stream of the audio-only item. Apart from the video's, which plays on once audio-only ends.
    @ObservationIgnored var audioOnlyStreamURL: URL?
    /// The stream the player is on, added to logged player errors so the exact URL that failed
    /// is visible.
    var playingStreamURL: URL? { route?.audioOnly == true ? audioOnlyStreamURL : lastAttemptedStreamURL }
    /// Position to seek to once the next item is ready.
    @ObservationIgnored var savedPositionToRestore: TimeInterval?
    /// `AVPlayerItemPlaybackStalled` (or rate→0) events of the playing item.
    var stallCount = 0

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
    /// `suspend()` stopped this load, a reload or a quality change before its item played.
    @ObservationIgnored var stoppedBySuspend = false
    /// This load's iOS request (or the cached answer of one) got the video: a VisionOS block
    /// after that is that client's, not the network's.
    @ObservationIgnored var iOSAnswered = false
    /// A reload of a video whose item failed while paused: the new item stays paused.
    @ObservationIgnored var startsPaused = false
    /// The clients whose stream failed mid-play once; a second failure puts the client in
    /// `refusedSources`.
    @ObservationIgnored var sourcesFailedMidPlay: Set<FallbackSource> = []
    /// The clients whose files the CDN kept refusing mid-play, even after a reload with fresh
    /// URLs: the reloads of this load ask the others.
    @ObservationIgnored var refusedSources: Set<FallbackSource> = []
    /// The video's item while the audio-only item plays, to go back to.
    @ObservationIgnored var videoItemBeforeAudioOnly: AVPlayerItem?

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

    /// The parked item is re-opened: the start latency is measured again from now.
    func reopen() {
        // A reload the close cut short kept it for an item that never came.
        savedPositionToRestore = nil
        videoLoadStartedAt = Date()
        timeToPlayMs = 0
        timeToHighQualityMs = 0
        cacheStatusSummary = ""
    }

    /// Cancels every task this load started.
    func cancelTasks() {
        for task in [loadTask, exhaustiveRetryTask, backgroundUpgradeTask, phase2Task, prefetchTask] {
            task?.cancel()
        }
    }
}
