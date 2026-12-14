import AVFoundation
import Foundation
import MediaPlayer
import Observation
import SmartTubeCore
import UIKit
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - PlaybackViewModel
//
// Manages video playback state and the AVPlayer instance.
// Mirrors the Android `PlaybackPresenter` + `PlayerUIController`.

@MainActor
@Observable
public final class PlaybackViewModel {

    // MARK: - Sub-module managers
    // Each manager owns a subset of playback state and exposes a narrow interface.
    // PlaybackViewModel is the coordinator that injects dependencies and forwards calls.

    let sponsorBlockManager: SponsorBlockSkipManager
    let captionsManager: CaptionsManager
    let audioManager: AudioTrackManager
    let qualityManager: PlaybackQualityManager

    // MARK: - State

    public internal(set) var playerInfo: PlayerInfo? {
        // A video opened from the Top Shelf was recorded in the device history by ID alone.
        didSet { if let video = playerInfo?.video { LocalWatchHistoryStore.shared.fillIn(video) } }
    }
    /// When the playing video was published, from its `/next` response. The `Video` the player
    /// was opened with may not know (opened from the Top Shelf, or a history entry).
    public internal(set) var publishedAt: Date?
    public internal(set) var isLoading: Bool = false {
        didSet { if !isLoading { retryStatusMessage = nil } }
    }
    /// Short user-facing message shown under the loading spinner when the player
    /// enters the multi-phase stream-negotiation fallback chain. `nil` while the
    /// fast path is still in-flight or after loading completes.
    public internal(set) var retryStatusMessage: String?
    /// Timestamp set at the start of `load(video:)` — used to log total video-start latency.
    var videoLoadStartedAt: Date = .distantPast
    /// Video ID (and title) that `load(video:)` was last called with. Compared against
    /// `currentVideo.id` when `isPlaying` fires for the first time in each load cycle
    /// to detect a wrong-video outcome (fix236).
    var intendedVideoId: String?
    var intendedVideoTitle: String?
    /// Set to `true` at the start of each `load()` and cleared on the first
    /// `isPlaying = true` of that load cycle so the check fires exactly once.
    var pendingWrongVideoCheck: Bool = false
    public internal(set) var isPlaying: Bool = false {
        didSet {
            guard isPlaying, !oldValue else { return }
            #if DEBUG
            // fix13: Cross-process Darwin notification for UI-test timing.
            // XCTDarwinNotificationExpectation in TVVideoPlaybackBenchmarkUITests receives
            // this within ~1 ms when playback starts, bypassing XCTest's ~1.2 s
            // accessibility-settle delay. Debug builds only: nothing else listens.
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("com.void.smarttube.player.ready" as CFString),
                nil, nil, true
            )
            #endif
            checkWrongVideoOnFirstPlay()
        }
    }
    public internal(set) var videoEnded: Bool = false
    public internal(set) var currentTime: TimeInterval = 0
    public internal(set) var duration: TimeInterval = 0

    // MARK: - Forwarding computed properties (views unchanged)

    public internal(set) var availableFormats: [VideoFormat] {
        get { qualityManager.availableFormats }
        set { qualityManager.availableFormats = newValue }
    }
    public internal(set) var selectedFormat: VideoFormat? {
        get { qualityManager.selectedFormat }
        set { qualityManager.selectedFormat = newValue }
    }

    public internal(set) var sponsorSegments: [SponsorSegment] {
        get { sponsorBlockManager.sponsorSegments }
        set { sponsorBlockManager.sponsorSegments = newValue }
    }
    public internal(set) var currentToastSegment: SponsorSegment? {
        get { sponsorBlockManager.currentToastSegment }
        set { sponsorBlockManager.currentToastSegment = newValue }
    }
    public internal(set) var availableCaptions: [CaptionTrack] {
        get { captionsManager.availableCaptions }
        set { captionsManager.availableCaptions = newValue }
    }
    public internal(set) var selectedCaption: CaptionTrack? {
        get { captionsManager.selectedCaption }
        set { captionsManager.selectedCaption = newValue }
    }
    public internal(set) var currentCaptionCue: CaptionCue? {
        get { captionsManager.currentCaptionCue }
        set { captionsManager.currentCaptionCue = newValue }
    }
    public internal(set) var availableAudioTracks: [AudioTrack] {
        get { audioManager.availableAudioTracks }
        set { audioManager.availableAudioTracks = newValue }
    }
    public internal(set) var selectedAudioTrack: AudioTrack? {
        get { audioManager.selectedAudioTrack }
        set { audioManager.selectedAudioTrack = newValue }
    }
    public internal(set) var relatedVideos: [Video] = []
    public internal(set) var chapters: [Chapter] = []
    public internal(set) var hasPrevious: Bool = false
    public internal(set) var hasNext: Bool = false
    /// The last stream URL handed to AVPlayer (primary or fallback). Added to logged
    /// player errors so the exact URL that failed is visible.
    var lastAttemptedStreamURL: URL?
    public var error: Error? {
        didSet {
            guard let error else { return }
            let nsError = error as NSError
            // Transient connectivity errors are expected in poor-network conditions and are
            // not actionable. Logging them as errors flooded the log — skip them.
            //   -1    = unknown (generic network failure, same signal as below)
            //   -999  = request cancelled (AVPlayer or URLSession cancelled in-flight
            //           request — user navigated away or a superseded task was cancelled)
            //   -1001 = request timed out (slow server or poor connectivity)
            //   -1005 = network connection lost
            //   -1009 = device offline
            //   -1202 = invalid/untrusted certificate (SSL inspection proxy, user-side issue)
            let transientCodes = [-1, -999, -1001, -1005, -1009, -1202]
            guard !(nsError.domain == NSURLErrorDomain && transientCodes.contains(nsError.code)) else {
                return
            }
            // APIError.unavailable means YouTube's server returned a known-unplayable status
            // (bot-detection, rate-limit, private/members-only, region block, cipher-protected
            // URLs). These are never app bugs — don't log them as player errors.
            // Pattern-match directly on the type rather than relying on NSError.code
            // (which shifts when enum cases are reordered).
            // APIError.ipBlocked is logged in the loading path — skip double-logging here.
            if let apiError = error as? APIError {
                if case .unavailable = apiError { return }
                if case .ipBlocked = apiError { return }
            }
            playerLog.logError(
                error,
                context: [
                    "video_id": currentVideo?.id ?? "unknown",
                    "video_title": currentVideo?.title ?? "unknown",
                    "stream_url": lastAttemptedStreamURL?.logDescription ?? "none",
                    "error_message": error.localizedDescription,
                    "error_domain": nsError.domain,
                    "error_code": "\(nsError.code)",
                    "retry_attempts": "\(retryAttempts)",
                    "current_time": "\(Int(currentTime))s",
                ])
        }
    }
    public var controlsVisible: Bool = false
    let likeDislike: LikeDislikeController
    let comments: CommentsController
    public var likeStatus: LikeStatus { likeDislike.likeStatus }
    public func like() { likeDislike.like(videoId: currentVideo?.id) }
    public func dislike() { likeDislike.dislike(videoId: currentVideo?.id) }
    /// The like count for the player's Like action; `nil` when unknown.
    var voteCounts: VideoVoteCounts? { likeDislike.voteCounts }
    /// What the signed-in `/next` response said about subscribing to this video's channel.
    var reportedSubscription: (videoId: String, subscribed: Bool)?
    public internal(set) var statsForNerdsVisible: Bool = false
    public internal(set) var statsSnapshot: StatsForNerdsSnapshot = .empty
    /// End-screen cards to overlay during the final seconds of the video.
    public internal(set) var endCards: [EndCard] = []
    /// When `true`, the player loads only the audio-only adaptive stream and displays
    /// the video thumbnail in place of the player layer. Updated from `AppSettings.audioOnlyMode`.
    public var isAudioOnlyMode: Bool = false
    /// `true` when an actual audio-only AVPlayerItem (not HLS) is the current item.
    /// Used by `toggleAudioOnlyLive` to decide whether to reload HLS on turn-off.
    var audioOnlyItemActive: Bool = false

    // MARK: - Audio tracks (forwarded to AudioTrackManager)

    /// True if playback was active when `suspend()` was last called.
    /// Used by `PlayerView.onAppear` to decide whether to resume after a
    /// sheet dismissal — prevents overriding an intentional user pause.
    public internal(set) var wasPlayingBeforeSuspend: Bool = false

    /// True when there is a chapter ahead of the current playhead position.
    public var hasNextChapter: Bool {
        chapters.contains { $0.startTime > currentTime }
    }

    // MARK: - History

    /// Videos played before the current one (oldest first).
    var history: [Video] = []
    /// The video currently loaded (nil before first load).
    var currentVideo: Video?
    /// When "Keep up with live" last jumped to the live edge.
    @ObservationIgnored var lastLiveCatchUp: Date?

    // MARK: - AVPlayer

    public let player = AVPlayer()
    @ObservationIgnored nonisolated(unsafe) var timeObserver: Any?
    @ObservationIgnored nonisolated(unsafe) var audioSessionObserver: Any?
    @ObservationIgnored nonisolated(unsafe) var rateObserver: NSKeyValueObservation?
    /// Retains the playlist loader behind the tvOS "4K via AV1" item (AVAssetResourceLoader
    /// holds its delegate weakly). Replaced on each AV1 attempt.
    @ObservationIgnored var av1PlaylistLoader: InMemoryPlaylistLoader?
    @ObservationIgnored var connectionWatch = ConnectionWatch()
    /// Watch `AVPlayerItem.failedToPlayToEndTime` and the error log (`+FailureRecovery`).
    @ObservationIgnored nonisolated(unsafe) var playbackFailureObserverTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) var errorLogObserverTask: Task<Void, Never>?
    /// The current item's status, for a stream that fails while paused (`+FailureRecovery`).
    @ObservationIgnored nonisolated(unsafe) var itemStatusObserver: NSKeyValueObservation?
    /// Reloads spent on the current video after mid-play stream failures.
    @ObservationIgnored var failureRecovery = PlaybackFailureRecovery()
    /// The last item seen playing, so a mid-play failure is told apart from a stream that
    /// never started (whose failure the loading code handles).
    @ObservationIgnored weak var playingItem: AVPlayerItem?
    /// The VisionOS player request for the tvOS VP9/AV1 path, started at the top of
    /// `loadAsync` so it runs alongside the regular request. Shared by the AV1 and VP9 attempts.
    @ObservationIgnored var tvCodecInfoFetch: (videoId: String, task: Task<Result<PlayerInfo, any Error>, Never>)?
    /// The TV sign-in's Samsung TV formats for one video after a network block (nil inside: the
    /// request failed), so the AV1 and VP9 paths share one request; reset on every load.
    @ObservationIgnored var tvSignInAdaptive: (videoId: String, info: PlayerInfo?)?
    /// Tests only: stands in for the TV sign-in's prepared formats, which in the app need YouTube's
    /// player script (to solve `n`) and the CDN. Nil in the app.
    @ObservationIgnored var tvSignInFormatsForTesting: ((String) async -> PlayerInfo?)?
    /// After a network block the current video came through the TV sign-in's Samsung TV request,
    /// which has no HLS stream: only the AV1 byte-range and VP9 WebM paths can play it, at any
    /// height. Reset on every load.
    @ObservationIgnored var blockedWithoutHLS = false
    /// Serves the current video's VP9 WebM files as HLS when they came through the TV sign-in
    /// after a network block (`PlaybackViewModel+BlockedNetwork.swift`); stopped on every load.
    @ObservationIgnored var webMRemuxServer: WebMRemuxServer?
    /// The route playing the current video after a bot check; nil when the stream came the
    /// normal way. Set once the route is ready to play; reset on every load.
    var blockedNetworkRoute: BlockedNetworkRoute?
    /// Counts exhaustive retry cycles (0 = no retry yet). Set by exhaustiveRetry(video:originalError:).
    var retryAttempts: Int = 0
    /// The stream type that produced the current AVPlayerItem, set by each successful load path.
    /// Used by the slow-load log line to identify which fallback path was used.
    var lastSuccessfulStreamType: String = "unknown"
    /// Elapsed ms from `load()` to the first `readyToPlay` (low-quality fast-start frame). 0 = not yet measured.
    var timeToPlayMs: Int = 0
    /// Elapsed ms from `load()` to the quality-ramp task firing (readyToPlay +
    /// `PlaybackTuning.fastStartRampDelay`). 0 = not yet measured.
    var timeToHighQualityMs: Int = 0
    /// Cache hit/miss summary set at load time (e.g. "pi:HIT").
    var cacheStatusSummary: String = ""
    /// Task running the exhaustive retry loop; cancelled on new load or retryLoad.
    var exhaustiveRetryTask: Task<Void, Never>?
    var itemObserverTask: Task<Void, Never>?
    var endObserverTask: Task<Void, Never>?
    /// The tracking URLs of the video loading now (cached, or the account-bound request), kept
    /// for the stream routes that start the second loading phase themselves.
    var trackingInputs: TrackingInputs?
    /// Picks and loads what plays after the current video ended (see `handlePlaybackEnd()`).
    var playbackEndTask: Task<Void, Never>?
    var stallObserverTask: Task<Void, Never>?
    /// Observes `AVPlayerItem.duration` via KVO after `.readyToPlay` for HLS streams
    /// where the duration is `.invalid` at ready-time and arrives later. Cancelled in `stop()`.
    var durationObserverTask: Task<Void, Never>?
    /// Number of `AVPlayerItemPlaybackStalled` (or rateObserver rate→0) events in this session.
    var stallCount: Int = 0
    /// True while `replaceCurrentItem` is executing; guards the rate observer from
    /// treating the transient rate-drop as an unexpected external pause.
    var isSwappingItem: Bool = false
    /// True while an AVAudioSession interruption (e.g. Siri or another app's audio) is in
    /// progress. Suppresses the rate-observer's stall detection/recovery so a
    /// deliberate interruption-pause isn't mistaken for a playback stall (#244).
    var isHandlingAudioInterruption: Bool = false
    /// True while Apple's AVPlayerViewController owns play/pause (tvOS native player trial).
    /// The rate observer then treats rate changes as the user's play/pause and only syncs
    /// `isPlaying`, instead of treating a pause as a stall and resuming playback.
    var transportIsSystemOwned: Bool = false
    /// The `player.defaultRate` this app last set (Remember Speed per Channel): any other
    /// value comes from Apple's speed menu. See `PlaybackViewModel+ChannelSpeed.swift`.
    @ObservationIgnored var appliedDefaultRate: Float = 0
    /// What `appliedDefaultRate` was set for (video, channel, effective speed); a change resyncs it.
    @ObservationIgnored var defaultRateSyncKey: String?
    /// Saves the per-channel speeds after the user picks a speed (the settings store's copy;
    /// `settings` here is the view model's own).
    @ObservationIgnored var saveChannelPlaybackSpeeds: (@MainActor ([String: Double]) -> Void)?
    /// Captures `isPlaying` at the start of an audio interruption so playback can be
    /// resumed on `.ended` only if it was actually playing before the call (#244).
    var wasPlayingBeforeInterruption: Bool = false
    /// True from when a quality-change replaceCurrentItem fires until readyToPlay is
    /// handled. The time observer skips currentTime updates during this window so the
    /// UI position is preserved and any user seek during transition is not lost.
    var isQualityChangePending: Bool = false {
        didSet {
            if isQualityChangePending, !oldValue { playsAfterQualityChange = player.rate != 0 }
            if isQualityChangePending { positionHoldTicket &+= 1 }
        }
    }
    /// Changes whenever `isQualityChangePending` is set, so a reload ends only its own hold
    /// (`endPositionHold`).
    @ObservationIgnored var positionHoldTicket = 0
    /// Whether the video was playing when the current quality change began: a paused video
    /// stays paused when the new item is ready.
    @ObservationIgnored var playsAfterQualityChange = true
    var hlsVariantURLs: [Int: URL] {
        get { qualityManager.hlsVariantURLs }
        set { qualityManager.hlsVariantURLs = newValue }
    }
    var controlsTimer: Task<Void, Never>?
    let sleepTimer = SleepTimerController()
    /// The remote command targets this view model added (`addRemoteCommandTarget`).
    @ObservationIgnored var remoteCommandTargets: [(command: MPRemoteCommand, target: Any)] = []
    /// Pauses the next video when the sleep timer fired between two videos.
    @ObservationIgnored var sleepTimerPauseObserver: NSKeyValueObservation?
    /// Remaining minutes on the sleep timer (nil = off). Observable so PlayerView can show it.
    public var sleepTimerMinutes: Int? { sleepTimer.sleepTimerMinutes }
    public func setSleepTimer(minutes: Int?) {
        sleepTimer.setSleepTimer(minutes: minutes) { [weak self] in
            self?.sleepTimerFired()
        }
    }
    /// Available sleep timer durations in minutes.
    public static let sleepTimerOptions: [Int] = [15, 30, 45, 60]
    /// Position to seek to once the AVPlayerItem is ready.
    var savedPositionToRestore: TimeInterval?
    /// Manages watch-history state: position saving, playback-started ping,
    /// and watchtime segment reporting. See WatchtimeTracker.
    var tracker: WatchtimeTracker

    // AVMediaSelectionGroup (forwarded to AudioTrackManager)

    // Caption cues (forwarded to CaptionsManager)
    /// Tracks the in-flight loadAsync so it can be cancelled if load() is called again.
    var loadTask: Task<Void, Never>?
    /// Bumped by `load()` and `close()`; see `PlaybackViewModel+LoadGeneration.swift`.
    @ObservationIgnored var loadGeneration = 0
    /// The AndroidVR upgrade after the Android progressive file started; cancelled by
    /// `load()` and `stop()`.
    @ObservationIgnored var backgroundUpgradeTask: Task<Void, Never>?
    /// Phase 2 background work: nextInfo, endCards, trackingURLs, neighbour prefetch.
    /// Cancelled at the start of every new load() and in stop().
    var phase2Task: Task<Void, Never>?
    /// The load (generation and video) Phase 2 was last started for: once per load.
    @ObservationIgnored var phase2Load: (generation: Int, videoId: String)?
    /// What the preload cache held for the video loading now, for Phase 2 on any route.
    @ObservationIgnored var prefetched: (videoId: String, data: CachedVideoData)?
    /// Background prefetch task: either fetches AndroidVR playerInfo (muxed fallback)
    /// or pre-warms AVAssetTrack arrays for the user's preferred quality tier.
    /// Cancelled on every new video load.
    var prefetchTask: Task<Void, Never>?
    // fix12: videoId of the item stop() left alive in player.currentItem (parked).
    // When load() is called for the same id and the item is still .readyToPlay, the
    // entire exhaustiveRetry race (~1.27s) is skipped — audio session re-activated and
    // playback resumes in <0.1s. Cleared when a different video is requested.
    var parkedVideoId: String?

    // MARK: - Now Playing cache
    // Never read nowPlayingInfo back from MPNowPlayingInfoCenter — doing a
    // read-modify-write while MediaPlayer is processing on its accessQueue
    // causes EXC_BREAKPOINT. Mirror the dict locally instead.
    @ObservationIgnored var nowPlayingInfoCache: [String: Any] = [:]
    // Cached thumbnail for MPMediaItemArtwork.
    var cachedArtwork: UIImage?
    @ObservationIgnored var cachedArtworkVideoID: String?

    // MARK: - Dependencies

    let api: any InnerTubeAPIProtocol
    /// Prefetched player data (`VideoPreloadCache.shared` in the app).
    let preloadCache: any PlaybackPreloadCache
    let sponsorBlock: SponsorBlockService
    public var settings: AppSettings
    /// Saves a caption language pick to the app's settings (the view wires it to the store);
    /// `settings` is only this player's copy.
    @ObservationIgnored public var persistCaptionLanguage: (@MainActor (String?) -> Void)?
    var hasAuthToken: Bool = false
    var currentAuthToken: String?

    public init(
        api: any InnerTubeAPIProtocol = InnerTubeAPI(),
        preloadCache: any PlaybackPreloadCache = VideoPreloadCache.shared,
        sponsorBlock: SponsorBlockService = SponsorBlockService(),
        settings: AppSettings = AppSettings()
    ) {
        self.api = api
        self.preloadCache = preloadCache
        self.tracker = WatchtimeTracker(api: api)
        self.sponsorBlock = sponsorBlock
        self.settings = settings

        // Create managers before any other setup (they hold no back-references yet).
        let sbm = SponsorBlockSkipManager()
        let cam = CaptionsManager()
        let aqm = PlaybackQualityManager(player: player)
        let atm = AudioTrackManager(player: player)
        self.sponsorBlockManager = sbm
        self.captionsManager = cam
        self.qualityManager = aqm
        self.audioManager = atm
        self.likeDislike = LikeDislikeController(
            api: api,
            logError: { msg in playerLog.error("[likeDislike] \(msg)") }
        )
        self.comments = CommentsController(api: api)

        player.allowsExternalPlayback = true
        do {
            // Only configure the audio category at init time. setActive(true) is
            // deliberately deferred to loadAsync (PlaybackViewModel+Loading.swift ~line 494)
            // so that cold-launching the app does not interrupt background audio from
            // other apps before the user starts a video (GitHub issue #54).
            // setCategory alone does not interrupt other apps per AVAudioSession docs.
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        } catch {
            playerLog.error("AVAudioSession category setup failed: \(error.localizedDescription)")
        }
        setupTimeObserver()
        setupRateObserver()
        setupPlaybackFailureObservers()
        setupRemoteCommandCenter()
        setupAudioSessionObserver()

        // Wire delegates (self is now fully initialised).
        sbm.delegate = self
        sbm.player = player
        aqm.delegate = self
        atm.delegate = self
    }

    isolated deinit {
        if let obs = timeObserver { player.removeTimeObserver(obs) }
        rateObserver?.invalidate()
        playbackFailureObserverTask?.cancel()
        errorLogObserverTask?.cancel()
        itemStatusObserver?.invalidate()
        for task in [loadTask, exhaustiveRetryTask, itemObserverTask, endObserverTask, stallObserverTask] {
            task?.cancel()
        }
        for task in [durationObserverTask, phase2Task, prefetchTask, backgroundUpgradeTask] { task?.cancel() }
        webMRemuxServer?.stop()
        if let obs = audioSessionObserver { NotificationCenter.default.removeObserver(obs) }
        // Only its own: another player may be the active one by now.
        removeOwnRemoteCommandTargets()
    }

    // MARK: - Load video

    /// The ID of the video currently loaded (or being loaded). Exposed so PlayerView
    /// can detect spurious onAppear/onDisappear cycles (e.g. when a ShareLink sheet
    /// temporarily covers the player) and skip unnecessary reloads.
    public var currentVideoId: String? { currentVideo?.id }

    public func updateSettings(_ newSettings: AppSettings) {
        settings = newSettings
        isAudioOnlyMode = newSettings.audioOnlyMode
    }
}

// MARK: - Delegate conformances

extension PlaybackViewModel: SponsorBlockDelegate {
    public func snapCurrentTime(to seconds: Double) { currentTime = seconds }
}

extension PlaybackViewModel: QualityContext {}

extension PlaybackViewModel: QualityEventHandler {
    func loadAudioTracks(from item: AVPlayerItem) {
        audioManager.loadAudioTracks(from: item)
    }

    func qualityItemDidBecomeReady(_ item: AVPlayerItem, seekTo time: TimeInterval) {
        // Clear the quality-change freeze so the time observer resumes.
        isQualityChangePending = false
        // currentTime was preserved during the transition (time observer suspended).
        // If the user seeked while the new item was loading, currentTime reflects
        // their intent (set in seek(to:) completion handler); otherwise it holds
        // the position captured at quality-change start.
        // Either way, currentTime is the authoritative target; `time` is the fallback
        // when currentTime is 0 (e.g. video is at the very start).
        let seekTarget = currentTime > 0 ? currentTime : time
        playerLog.notice(
            "[quality] readyToPlay — seekTarget=\(seekTarget)s (currentTime=\(currentTime)s savedTime=\(time)s)")
        if seekTarget > 0 { seek(to: seekTarget) }
        resumeAfterQualityChange()
        loadAudioTracks(from: item)
    }

    func qualityItemDidFail(error: Error?, quality: AppSettings.VideoQuality, hasAppliedH264Cap: Bool) async {
        let nsErr = (error as? NSError) ?? NSError(domain: "", code: 0)
        let action = qualityRecoveryAction(
            for: nsErr,
            quality: quality,
            hasAppliedH264Cap: hasAppliedH264Cap
        )
        switch action {
        case .retry403Recovery:
            if let video = currentVideo {
                playerLog.notice("Quality-switch 403 — invalidating cache and re-fetching player info")
                qualityManager.selectedFormat = nil
                await recoverFailedQualitySwitch(video: video, error: error)
            } else {
                isQualityChangePending = false
            }
        case .revertToAuto:
            playerLog.notice("Quality-switch failed — reverting selectedFormat to Auto")
            qualityManager.selectedFormat = nil
            await qualityManager.reloadHLSItem(seekTo: currentTime, quality: .auto)
        case .retryWithH264Cap:
            playerLog.notice("Auto HLS Cannot Decode — retrying with H.264 bitrate cap")
            qualityManager.hasAppliedH264Cap = true
            await qualityManager.reloadHLSItemH264Capped(seekTo: currentTime)
        case .fail(let e):
            isQualityChangePending = false
            self.error = e
        }
    }

    func qualitySelectDASHFormat(videoURL: URL, audioURL: URL, seekTo: TimeInterval) async {
        await rebuildCompositionForQuality(videoURL: videoURL, audioURL: audioURL, seekTo: seekTo)
    }

    // MARK: - Wrong-video detection (fix236)

    /// Fires once per `load()` cycle when `isPlaying` transitions to `true`.
    /// Compares `currentVideo.id` against `intendedVideoId` set at `load()` time.
    /// On mismatch: logs both videos as an error.
    private func checkWrongVideoOnFirstPlay() {
        guard pendingWrongVideoCheck else { return }
        pendingWrongVideoCheck = false
        guard let intended = intendedVideoId,
            let active = currentVideo,
            active.id != intended
        else { return }
        playerLog.error(
            "[WrongVideo] MISMATCH at readyToPlay — intended=\(intended) (\((intendedVideoTitle ?? intended).prefix(60))) active=\(active.id) (\(active.title.prefix(60)))"
        )
    }
}

extension PlaybackViewModel: AudioTrackDelegate {}
