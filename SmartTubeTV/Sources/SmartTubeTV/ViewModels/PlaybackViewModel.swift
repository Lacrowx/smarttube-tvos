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
    public internal(set) var hasPrevious: Bool = false
    public var controlsVisible: Bool = false
    let comments: CommentsController
    public internal(set) var statsForNerdsVisible: Bool = false
    public internal(set) var statsSnapshot: StatsForNerdsSnapshot = .empty
    /// When `true`, the player loads only the audio-only adaptive stream and displays
    /// the video thumbnail in place of the player layer. Updated from `AppSettings.audioOnlyMode`.
    public var isAudioOnlyMode: Bool = false

    // MARK: - History

    /// Oldest first.
    var history: [Video] = []

    // MARK: - AVPlayer

    let stage = PlayerStage()
    public var player: AVPlayer { stage.player }
    @ObservationIgnored nonisolated(unsafe) var timeObserver: Any?
    @ObservationIgnored nonisolated(unsafe) var audioSessionObserver: Any?
    @ObservationIgnored nonisolated(unsafe) var rateObserver: NSKeyValueObservation?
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
    /// Tests only: stands in for the TV sign-in's prepared formats, which in the app need YouTube's
    /// player script (to solve `n`) and the CDN. Nil in the app.
    @ObservationIgnored var tvSignInFormatsForTesting: ((String) async -> PlayerInfo?)?
    /// The state of the current load (`PlaybackSession`), replaced by every `load()`.
    var session: PlaybackSession
    /// `close()` ran and no `load()` since: no task may write state any more.
    @ObservationIgnored var isClosed = false
    var endObserverTask: Task<Void, Never>?
    /// Picks and loads what plays after the current video ended (see `handlePlaybackEnd()`).
    var playbackEndTask: Task<Void, Never>?
    /// The recommendation the Up Next card counts down to (`countDownToUpNext(_:)`).
    var upNext: UpNextCountdown?
    /// Tests set 0: the recommendation then plays at once, with no card.
    var upNextCountdownSeconds = PlaybackTuning.upNextCountdownSeconds
    /// Shorts sets false: at a short's end its list plays on, not a "Play Next" pick.
    @ObservationIgnored var playsPlayNextPickAtEnd = true
    /// Tests set `.zero`: the cascade then stops after its first source.
    @ObservationIgnored var fallbackCascadeDeadline = PlaybackTuning.fallbackCascadeDeadline
    @ObservationIgnored private var hideObserverTasks: [Task<Void, Never>] = []
    /// True while an AVAudioSession interruption (e.g. Siri or another app's audio) is in
    /// progress. Suppresses the rate-observer's stall detection/recovery so a
    /// deliberate interruption-pause isn't mistaken for a playback stall (#244).
    var isHandlingAudioInterruption: Bool = false
    /// True while Apple's AVPlayerViewController owns play/pause (tvOS native player trial).
    /// The rate observer then treats rate changes as the user's play/pause and only syncs
    /// `isPlaying`, instead of treating a pause as a stall and resuming playback.
    var transportIsSystemOwned: Bool = false
    /// `handleBackground()` paused a playing video: `handleForeground()` plays it again.
    @ObservationIgnored var resumesInForeground = false
    /// The `player.defaultRate` this app last set (Remember Speed per Channel): any other
    /// value comes from Apple's speed menu. See `PlaybackViewModel+ChannelSpeed.swift`.
    @ObservationIgnored var appliedDefaultRate: Float = 0
    /// What `appliedDefaultRate` was set for (video, channel, effective speed); a change resyncs it.
    @ObservationIgnored var defaultRateSyncKey: String?
    /// With Remember Speed per Channel off: the speed last picked in Apple's speed menu.
    @ObservationIgnored var speedMenuPick: Double?
    /// Saves the per-channel speeds after the user picks a speed (the settings store's copy;
    /// `settings` here is the view model's own).
    @ObservationIgnored var saveChannelPlaybackSpeeds: (@MainActor ([String: Double]) -> Void)?
    /// Takes the player out of Apple's player view (set by that view).
    @ObservationIgnored var detachPlayerView: (@MainActor () -> Void)?
    /// Captures `isPlaying` at the start of an audio interruption so playback can be
    /// resumed on `.ended` only if it was actually playing before the call (#244).
    var wasPlayingBeforeInterruption: Bool = false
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
    /// See WatchtimeTracker.
    var tracker: WatchtimeTracker

    // videoId of the item stop() left alive in player.currentItem. load() reuses it for the same id while it is
    // still .readyToPlay; cleared when a different video is requested.
    var parkedVideoId: String?

    // MARK: - Now Playing cache
    // Never read nowPlayingInfo back from MPNowPlayingInfoCenter — doing a
    // read-modify-write while MediaPlayer is processing on its accessQueue
    // causes EXC_BREAKPOINT. Mirror the dict locally instead.
    @ObservationIgnored var nowPlayingInfoCache: [String: Any] = [:]
    var cachedArtwork: UIImage?
    @ObservationIgnored var cachedArtworkVideoID: String?

    // MARK: - Dependencies

    let api: any InnerTubeAPIProtocol
    /// Prefetched player data (`VideoPreloadCache.shared` in the app).
    let preloadCache: any PlaybackPreloadCache
    let sponsorBlock: SponsorBlockService
    let deArrow: DeArrowService
    let environment: PlaybackEnvironment
    public var settings: AppSettings
    /// Saves a caption language pick to the app's settings (the view wires it to the store);
    /// `settings` is only this player's copy.
    @ObservationIgnored public var persistCaptionLanguage: (@MainActor (String?) -> Void)?
    var hasAuthToken: Bool = false
    var currentAuthToken: String?

    init(
        api: any InnerTubeAPIProtocol = InnerTubeAPI(),
        preloadCache: any PlaybackPreloadCache = VideoPreloadCache.shared,
        sponsorBlock: SponsorBlockService = SponsorBlockService(),
        deArrow: DeArrowService = .shared,
        settings: AppSettings = AppSettings(),
        environment: PlaybackEnvironment = PlaybackEnvironment()
    ) {
        self.api = api
        self.preloadCache = preloadCache
        self.tracker = WatchtimeTracker(api: api)
        self.sponsorBlock = sponsorBlock
        self.deArrow = deArrow
        self.settings = settings
        self.environment = environment

        // Create managers before any other setup (they hold no back-references yet).
        let sbm = SponsorBlockSkipManager()
        let cam = CaptionsManager()
        let aqm = PlaybackQualityManager(player: stage, environment: environment)
        let atm = AudioTrackManager(player: stage.player)
        self.sponsorBlockManager = sbm
        self.captionsManager = cam
        self.qualityManager = aqm
        self.audioManager = atm
        self.session = PlaybackSession(of: PlaybackSession.noVideo, generation: 0, api: api)
        self.comments = CommentsController(api: api)

        player.allowsExternalPlayback = true
        do {
            // Only configure the audio category at init time. setActive(true) is
            // deliberately deferred to loadAsync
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
        observeFeedHideNotifications()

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
        session.end()
        endObserverTask?.cancel()
        hideObserverTasks.forEach { $0.cancel() }
        if let obs = audioSessionObserver { NotificationCenter.default.removeObserver(obs) }
        // Only its own: another player may be the active one by now.
        removeOwnRemoteCommandTargets()
    }

    /// "Not interested" and "Don't recommend channel", picked on a page over the player.
    private func observeFeedHideNotifications() {
        hideObserverTasks = [
            observeNotifications(named: .hideVideoFromFeed, for: self) { owner, note in
                guard let videoId = note.userInfo?["videoId"] as? String else { return }
                owner.session.fetchedRelatedVideos.removeAll { $0.id == videoId }
            },
            observeNotifications(named: .hideChannelFromFeed, for: self) { owner, note in
                guard let channelId = note.userInfo?["channelId"] as? String else { return }
                owner.session.fetchedRelatedVideos.removeAll { $0.channelId == channelId }
            },
        ]
    }

    // MARK: - Load video

    /// Lets PlayerView ignore spurious onAppear/onDisappear cycles (e.g. a ShareLink sheet) without reloading.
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

    func qualityItemWillPlay(from url: URL) {
        logStep("[quality] trying \(url.logDescription)")
        session.lastAttemptedStreamURL = url
    }

    func qualityItemDidBecomeReady(_ item: AVPlayerItem, seekTo time: TimeInterval) {
        // Clear the quality-change freeze so the time observer resumes.
        isQualityChangePending = false
        // currentTime holds the preserved position or the user's seek during the load; `time` is the fallback
        let seekTarget = currentTime > 0 ? currentTime : time
        logStep(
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
            if currentVideo != nil {
                logStep("Quality-switch 403 — invalidating cache and re-fetching player info")
                qualityManager.selectedFormat = nil
                recoverFailedQualitySwitch(for: session, error: error)
            } else {
                isQualityChangePending = false
            }
        case .revertToAuto:
            logStep("Quality-switch failed — reverting selectedFormat to Auto")
            qualityManager.selectedFormat = nil
            await qualityManager.reloadHLSItem(seekTo: currentTime, quality: .auto)
        case .retryWithH264Cap:
            logStep("Auto HLS Cannot Decode — retrying with H.264 bitrate cap")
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
}

extension PlaybackViewModel: AudioTrackDelegate {}
