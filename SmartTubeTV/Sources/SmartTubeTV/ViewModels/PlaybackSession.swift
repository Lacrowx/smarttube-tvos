@preconcurrency import AVFoundation
import Foundation
import Observation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

/// The state of one `load()`, and what its tasks work on: they get it passed along, so a task that
/// outlives the load can only change what nobody shows any more. The next load replaces it as a
/// whole. `stop()` cancels its tasks; the same-video re-open of a parked item keeps it.
@MainActor
@Observable
final class PlaybackSession {
    /// What the player opened; `noVideo` before the first load.
    var video: Video
    static let noVideo = Video(id: "", title: "", channelTitle: "")
    var hasVideo: Bool { !video.id.isEmpty }
    /// The number its log lines and journal entries carry (`LoadGeneration`): one more than the
    /// load before it, and again one more when its parked item is re-opened.
    @ObservationIgnored var generation: Int
    /// What plays the video (`PlaybackRoute`); nil until a route's item starts.
    var route: PlaybackRoute?

    // MARK: On screen

    /// The answer that plays, or is about to.
    var playerInfo: PlayerInfo? {
        // A video opened from the Top Shelf was recorded in the device history by ID alone.
        didSet { if let video = playerInfo?.video { LocalWatchHistoryStore.shared.fillIn(video) } }
    }
    /// When the video was published, from its `/next` response. The `Video` the player
    /// was opened with may not know (opened from the Top Shelf, or a history entry).
    var publishedAt: Date?
    /// The title and description from the `/next` response, in English like the feeds' titles.
    var nextTitle: String?
    var nextDescription: String?
    /// The title the video was uploaded with, once `OriginalTitles` has it (see `displayTitle`).
    var originalTitle: String?
    var chapters: [Chapter] = []
    /// The related videos as fetched, also those Settings hide.
    var fetchedRelatedVideos: [Video] = []
    var hasNext = false
    /// The account's vote and the video's like count.
    let likeDislike: LikeDislikeController
    /// What the signed-in `/next` response said about subscribing to the video's channel.
    var reportedSubscription: Bool?
    /// The video's end-screen cards; `endScreenCards` are the ones the player offers now.
    var endCards: [EndCard] = [] {
        didSet { updateEndScreen(at: currentTime) }
    }
    /// Playback has reached the creator's end screen (kept here so that views showing the cards
    /// don't redraw on every time tick).
    private(set) var endScreenStarted = false
    /// The end card the remote has highlighted in the end-screen bubble.
    var endScreenPick: Int?
    /// Up or Down led off the cards: both belong to AVKit's controls again.
    @ObservationIgnored var leftEndScreenCards = false

    // MARK: Picks

    let quality: PlaybackQualityManager
    let captions = CaptionsManager()
    let audio: AudioTrackManager
    let sponsorBlock = SponsorBlockSkipManager()

    // MARK: Playback

    var isLoading = false {
        didSet { if !isLoading { retryStatusMessage = nil } }
    }
    /// Short user-facing message shown under the loading spinner when the player
    /// enters the multi-phase stream-negotiation fallback chain. `nil` while the
    /// fast path is still in-flight or after loading completes.
    var retryStatusMessage: String?
    var isPlaying = false {
        didSet {
            #if DEBUG
            // Cross-process Darwin notification for UI-test timing.
            // XCTDarwinNotificationExpectation in TVVideoPlaybackBenchmarkUITests receives
            // this within ~1 ms when playback starts, bypassing XCTest's ~1.2 s
            // accessibility-settle delay. Debug builds only: nothing else listens.
            guard isPlaying, !oldValue else { return }
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("com.void.smarttube.player.ready" as CFString),
                nil, nil, true
            )
            #endif
        }
    }
    var videoEnded = false
    var currentTime: TimeInterval = 0
    var duration: TimeInterval = 0
    /// True if playback was active when `suspend()` was last called.
    /// Used by `PlayerView.onAppear` to decide whether to resume after a
    /// sheet dismissal — prevents overriding an intentional user pause.
    var wasPlayingBeforeSuspend = false
    var error: Error? {
        didSet { if let error { log(error) } }
    }

    // MARK: Progress

    /// What this load did so far (`logStep`).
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
    @ObservationIgnored var audioOnlyStream: AudioOnlyStream?
    /// The stream the player is on, added to logged player errors so the exact URL that failed
    /// is visible.
    var playingStreamURL: URL? { route?.audioOnly == true ? audioOnlyStream?.url : lastAttemptedStreamURL }
    /// Position to seek to once the next item is ready.
    @ObservationIgnored var savedPositionToRestore: TimeInterval?
    /// `AVPlayerItemPlaybackStalled` (or rate→0) events of the playing item.
    var stallCount = 0
    /// When "Keep up with live" last jumped to the live edge.
    @ObservationIgnored var lastLiveCatchUp: Date?

    // MARK: Stream

    /// The stream whose item the player got last, also while audio-only plays over it. Nil for the
    /// regular stream, which needs nothing kept.
    @ObservationIgnored var stream: PreparedStream? {
        didSet { if oldValue !== stream { oldValue?.helper?.stop() } }
    }
    /// True from when a quality-change replaceCurrentItem fires until readyToPlay is
    /// handled. The time observer skips currentTime updates during this window so the
    /// UI position is preserved and any user seek during transition is not lost.
    var isQualityChangePending = false {
        didSet { if isQualityChangePending { positionHoldTicket &+= 1 } }
    }
    /// Changes whenever `isQualityChangePending` is set, so a reload ends only its own hold
    /// (`endPositionHold`).
    @ObservationIgnored private(set) var positionHoldTicket = 0
    /// Whether the video was playing when the current quality change began: a paused video
    /// stays paused when the new item is ready.
    @ObservationIgnored var playsAfterQualityChange = true

    // MARK: Answers

    /// The VisionOS player request for the tvOS VP9/AV1 path, started at the top of
    /// `loadAsync` so it runs alongside the regular request. Shared by the AV1 and VP9 attempts.
    @ObservationIgnored var tvCodecInfoFetch: Task<Result<PlayerInfo, any Error>, Never>?
    /// The TV sign-in's answer after a network block, so the AV1 and VP9 paths share one request.
    @ObservationIgnored var tvSignInAdaptive: TVSignInAnswer?
    /// After a network block the video came through the TV sign-in's Samsung TV request, which
    /// has no HLS stream: only the AV1 byte-range and VP9 WebM paths can play it, at any height.
    @ObservationIgnored var blockedWithoutHLS = false
    /// What the preload cache held for the video loading now, for Phase 2 on any route.
    @ObservationIgnored var prefetched: CachedVideoData?
    /// The tracking URLs of the video loading now (cached, or the account-bound request), kept
    /// for the stream routes that start the second loading phase themselves.
    @ObservationIgnored var trackingInputs: TrackingInputs?
    /// Phase 2 has been started: once per load.
    @ObservationIgnored var startedPhase2 = false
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

    /// The load is over: another one replaced it, or the player closed.
    @ObservationIgnored private(set) var hasEnded = false
    /// Whether the running task may still change the player for this load: it is not cancelled, and the
    /// load has not ended.
    var isCurrent: Bool { !Task.isCancelled && !hasEnded }
    /// Every task started with `run`.
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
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
    /// Waits for what becomes of the item a route put in the player and went on
    /// (`PlaybackViewModel.install(_:for:then:)`).
    @ObservationIgnored var itemObserverTask: Task<Void, Never>?
    /// Watches for the duration of an HLS item that has none yet when it is ready.
    @ObservationIgnored var durationObserverTask: Task<Void, Never>?
    /// Watches the playing item for stalls (`PlaybackViewModel.observeStalls(of:for:)`).
    @ObservationIgnored var stallObserverTask: Task<Void, Never>?

    init(
        of video: Video, generation: Int, api: any InnerTubeAPIProtocol, stage: PlayerStage
    ) {
        self.video = video
        self.generation = generation
        likeDislike = LikeDislikeController(
            api: api,
            logError: { msg in playerLog.error("[likeDislike] \(msg)") }
        )
        quality = PlaybackQualityManager()
        audio = AudioTrackManager(player: stage.player)
        sponsorBlock.player = stage.player
    }

    /// The load becomes the player's: its managers act on the player through `viewModel` until `end()`.
    func attach(to viewModel: PlaybackViewModel) {
        audio.delegate = viewModel
        sponsorBlock.delegate = viewModel
    }

    /// Starts the load itself, also from a task `load()` has just ended (autoplay's).
    func start(_ operation: @escaping @MainActor () async -> Void) {
        loadTask = task(operation)
    }

    /// Starts a task that works for this load and ends with it. Started once the load has ended, or
    /// from a task of the load that was cancelled, it is cancelled too.
    @discardableResult
    func run(
        priority: TaskPriority? = nil, _ operation: @escaping @MainActor () async -> Void
    ) -> Task<Void, Never> {
        let task = task(priority: priority, operation)
        if Task.isCancelled || hasEnded { task.cancel() }
        tasks.append(task)
        return task
    }

    private func task(
        priority: TaskPriority? = nil, _ operation: @escaping @MainActor () async -> Void
    ) -> Task<Void, Never> {
        Task(priority: priority) { @MainActor [label] in
            await LoadGeneration.$current.withValue(label) { await operation() }
        }
    }

    /// Runs `operation` as the load's retry or reload, in place of the one under way.
    func retry(_ operation: @escaping @MainActor () async -> Void) {
        let retry = run(operation)
        exhaustiveRetryTask?.cancel()
        exhaustiveRetryTask = retry
    }

    /// Waits for what becomes of `item`, which the player got for this load.
    func outcome(of item: AVPlayerItem, in environment: PlaybackEnvironment) async -> InstallOutcome {
        await environment.outcome(of: item) { isCurrent }
    }

    /// What names this load in the log and the journal.
    var label: LoadGeneration { LoadGeneration(number: generation, videoId: video.id) }

    /// Logs `step` and adds it to the timeline.
    func logStep(_ step: String, failed: Bool = false) {
        LoadGeneration.$current.withValue(label) {
            if failed { playerLog.error(step) } else { playerLog.notice(step) }
        }
        timeline.add(step)
    }

    /// Drops the VisionOS answer (or request), so the next use asks again.
    func forgetVisionOSAnswer() {
        tvCodecInfoFetch?.cancel()
        tvCodecInfoFetch = nil
    }

    /// Notes where playback is: whether the creator's end screen shows.
    func updateEndScreen(at time: TimeInterval) {
        let started = !EndScreen.cards(endCards, at: time).isEmpty
        guard started != endScreenStarted else { return }
        endScreenStarted = started
        endScreenPick = nil
        leftEndScreenCards = false
    }

    private func log(_ error: Error) {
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
                "video_id": video.id,
                "video_title": video.title,
                "stream_url": playingStreamURL?.logDescription ?? "none",
                "error_message": error.localizedDescription,
                "error_domain": nsError.domain,
                "error_code": "\(nsError.code)",
                "retry_attempts": "\(retryAttempts)",
                "current_time": "\(Int(currentTime))s",
            ])
    }

    /// Ends the hold `ticket` began, unless a later reload or quality change has set the flag
    /// since: a cancelled reload must not end its successor's hold.
    func endPositionHold(_ ticket: Int) {
        if positionHoldTicket == ticket { isQualityChangePending = false }
    }

    // MARK: Stopping and going on

    /// A page covers the player: what is on its way to the player stops, the rest goes on.
    func suspend() {
        wasPlayingBeforeSuspend = isPlaying
        isPlaying = false
        // What is stopped here before its item played never finishes: returning starts it again.
        stoppedBySuspend = isLoading || isQualityChangePending
        // Late @Observable writes crash ("No Observable object of type SettingsStore found") after dismiss.
        loadTask?.cancel()
        loadTask = nil
        exhaustiveRetryTask?.cancel()
        exhaustiveRetryTask = nil
        // Each of these can start playback under the page: the upgrade and a quality switch
        // replace the item, the item's own handlers start a reload.
        backgroundUpgradeTask?.cancel()
        prefetchTask?.cancel()
        itemObserverTask?.cancel()
        cancelChange()
    }

    /// Back on the player, which plays the same item on.
    func resume() {
        wasPlayingBeforeSuspend = false
        isPlaying = true
    }

    /// The player lets go of the load: all its tasks end, its item stays for `reopen()`.
    func stop() {
        isPlaying = false
        cancelTasks()
        cancelChange()
    }

    /// The parked item plays on: the start latency is measured again from now, and a reload
    /// starts Phase 2 again, which `stop()` may have cut short.
    func reopen() {
        cancelTasks()
        generation &+= 1
        startedPhase2 = false
        // A reload the close cut short kept it for an item that never came.
        savedPositionToRestore = nil
        videoLoadStartedAt = Date()
        timeToPlayMs = 0
        timeToHighQualityMs = 0
        cacheStatusSummary = ""
        isLoading = false
        videoEnded = false
        error = nil
        wasPlayingBeforeSuspend = false
    }

    /// The load is over and its item won't play again: ends all it still has running.
    func end() {
        hasEnded = true
        cancelTasks()
        quality.cancel()
        captions.cancel()
        audio.delegate = nil
        sponsorBlock.delegate = nil
        forgetVisionOSAnswer()
        stream = nil
    }

    /// No new item is on its way any more: a switched item's handlers would restart playback or a
    /// reload, and a loading state left behind would keep `load()` from opening the video again.
    private func cancelChange() {
        quality.cancel()
        isQualityChangePending = false
        isLoading = false
    }

    /// Cancels every task this load started.
    func cancelTasks() {
        let named = [
            loadTask, exhaustiveRetryTask, backgroundUpgradeTask, phase2Task, prefetchTask, itemObserverTask,
            durationObserverTask, stallObserverTask,
        ]
        for task in tasks + named.compactMap(\.self) { task.cancel() }
        tasks = []
    }
}
