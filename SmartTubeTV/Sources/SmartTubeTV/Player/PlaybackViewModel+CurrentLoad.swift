import Foundation
import SmartTubeCore

// MARK: - What belongs to the current load
//
// The player's views, and what the user does in them, read and change the load the player is on
// (`session`). A load's own work goes through the `PlaybackSession` it was started for.

extension PlaybackViewModel {
    /// The current load's video; nil before the first load.
    var currentVideo: Video? {
        get { session.hasVideo ? session.video : nil }
        set { session.video = newValue ?? PlaybackSession.noVideo }
    }

    /// What plays the current video (`PlaybackRoute`); nil until a route's item starts.
    var route: PlaybackRoute? {
        get { session.route }
        set { session.route = newValue }
    }

    /// The route playing the current video after a bot check; nil when the stream came the
    /// normal way.
    var blockedNetworkRoute: BlockedNetworkRoute? {
        session.answerSource == .tvSignInAsLastResort ? nil : route?.blockedNetworkRoute
    }

    /// See `PlaybackSession.isQualityChangePending`.
    var isQualityChangePending: Bool {
        get { session.isQualityChangePending }
        set {
            if newValue, !session.isQualityChangePending { session.playsAfterQualityChange = player.rate != 0 }
            session.isQualityChangePending = newValue
        }
    }

    /// Starts keeping the position while a reload's new item loads (`isQualityChangePending`).
    /// Returns the ticket that ends it (`PlaybackSession.endPositionHold`).
    func beginPositionHold() -> Int {
        isQualityChangePending = true
        return session.positionHoldTicket
    }

    // MARK: What the screen shows

    public internal(set) var playerInfo: PlayerInfo? {
        get { session.playerInfo }
        set { session.playerInfo = newValue }
    }
    public var publishedAt: Date? { session.nextInfo?.publishedAt }
    var nextTitle: String? { session.nextInfo?.title }
    var nextDescription: String? { session.nextInfo?.description }
    public internal(set) var chapters: [Chapter] {
        get { session.chapters }
        set { session.chapters = newValue }
    }
    /// What Related shows, and Next, shuffle and autoplay pick from.
    public internal(set) var relatedVideos: [Video] {
        get { relatedVideos(of: session) }
        set { session.fetchedRelatedVideos = newValue }
    }
    func relatedVideos(of load: PlaybackSession) -> [Video] {
        FeedFilter(settings, for: .related, aiChannels: AIChannelStore.shared.matches)
            .apply(load.fetchedRelatedVideos)
    }
    public internal(set) var hasNext: Bool {
        get { session.hasNext }
        set { session.hasNext = newValue }
    }
    public var hasNextChapter: Bool {
        chapters.contains { $0.startTime > currentTime }
    }
    public var likeStatus: LikeStatus { session.likeDislike.likeStatus }
    public func like() { session.likeDislike.like(videoId: currentVideo?.id) }
    public func dislike() { session.likeDislike.dislike(videoId: currentVideo?.id) }
    /// The like count for the player's Like action; `nil` when unknown.
    var voteCounts: VideoVoteCounts? { session.likeDislike.voteCounts }
    public internal(set) var endCards: [EndCard] {
        get { session.endCards }
        set { session.endCards = newValue }
    }
    var endScreenPick: Int? {
        get { session.endScreenPick }
        set { session.endScreenPick = newValue }
    }
    var leftEndScreenCards: Bool {
        get { session.leftEndScreenCards }
        set { session.leftEndScreenCards = newValue }
    }

    // MARK: Picks

    public internal(set) var availableFormats: [VideoFormat] {
        get { session.quality.availableFormats }
        set { session.quality.availableFormats = newValue }
    }
    public internal(set) var selectedFormat: VideoFormat? {
        get { session.quality.selectedFormat }
        set { session.quality.selectedFormat = newValue }
    }
    var hlsVariantURLs: [Int: URL] {
        get { session.quality.hlsVariantURLs }
        set { session.quality.hlsVariantURLs = newValue }
    }
    public internal(set) var sponsorSegments: [SponsorSegment] {
        get { session.sponsorBlock.sponsorSegments }
        set { session.sponsorBlock.sponsorSegments = newValue }
    }
    public internal(set) var currentToastSegment: SponsorSegment? {
        get { session.sponsorBlock.currentToastSegment }
        set { session.sponsorBlock.currentToastSegment = newValue }
    }
    public internal(set) var availableCaptions: [CaptionTrack] {
        get { session.captions.availableCaptions }
        set { session.captions.availableCaptions = newValue }
    }
    public internal(set) var selectedCaption: CaptionTrack? {
        get { session.captions.selectedCaption }
        set { session.captions.selectedCaption = newValue }
    }
    public internal(set) var currentCaptionCue: CaptionCue? {
        get { session.captions.currentCaptionCue }
        set { session.captions.currentCaptionCue = newValue }
    }
    public internal(set) var availableAudioTracks: [AudioTrack] {
        get { session.audio.availableAudioTracks }
        set { session.audio.availableAudioTracks = newValue }
    }
    public internal(set) var selectedAudioTrack: AudioTrack? {
        get { session.audio.selectedAudioTrack }
        set { session.audio.selectedAudioTrack = newValue }
    }

    // MARK: Playback

    public internal(set) var isLoading: Bool {
        get { session.isLoading }
        set { session.isLoading = newValue }
    }
    public var retryStatusMessage: String? { session.retryStatusMessage }
    public internal(set) var isPlaying: Bool {
        get { session.isPlaying }
        set { session.isPlaying = newValue }
    }
    public internal(set) var videoEnded: Bool {
        get { session.videoEnded }
        set { session.videoEnded = newValue }
    }
    public internal(set) var currentTime: TimeInterval {
        get { session.currentTime }
        set { session.currentTime = newValue }
    }
    public internal(set) var duration: TimeInterval {
        get { session.duration }
        set { session.duration = newValue }
    }
    public internal(set) var wasPlayingBeforeSuspend: Bool {
        get { session.wasPlayingBeforeSuspend }
        set { session.wasPlayingBeforeSuspend = newValue }
    }
    public var error: Error? {
        get { session.error }
        set { session.error = newValue }
    }
}
