import Foundation
import SmartTubeCore

// MARK: - TVNativePlayerState

/// Everything the system player's menus, markers and info panel show. Read in the SwiftUI
/// body (so observation picks up changes) and handed to the representable as plain values.
struct TVNativePlayerState: Equatable {
    var formats: [VideoFormat]
    var selectedFormatID: UUID?
    var audioTracks: [AudioTrack]
    var selectedAudioID: String?
    /// The item has an HLS audio group, so Apple's own Audio menu already lists the languages.
    var systemAudioMenuListsTracks: Bool
    var captions: [CaptionTrack]
    var selectedCaptionID: String?
    var chapters: [Chapter]
    var segmentMarkers: [SegmentMarkerSpan]
    var segmentButton: SegmentButton?
    /// The transport bar's Undo Skip.
    var canReturnToSkipped: Bool
    var hasNext: Bool
    var hasPrevious: Bool
    var statsVisible: Bool
    var description: String
    var likeStatus: LikeStatus
    /// The like count, when known (`LikeDislikeController.voteCounts`).
    var voteCounts: VideoVoteCounts?
    var sleepTimerMinutes: Int?
    var audioOnly: Bool
    /// `nil` when the video isn't played from the queue (no shuffle to toggle).
    var queueShuffle: Bool?
    var hasChannel: Bool
    /// Signed in with a known channel: whether the account subscribes to it (`nil` hides
    /// Subscribe / Unsubscribe).
    var subscribed: Bool?
    /// Signed in: the playing video in Watch Later (`nil` hides the save actions).
    var watchLater: TVNativeWatchLaterState?
    /// Settings: Up on the remote jumps to the next chapter while the controls are hidden.
    var upSkipsToNextChapter: Bool
    /// The recommendation the Up Next card counts down to; Select plays it at once.
    var upNextVideoId: String?
    /// The end-screen bubble's cards (0 while it isn't shown) and the highlighted one.
    var endScreenPickCount: Int
    var endScreenPick: Int?
    var hasError: Bool
    /// Settings: the phone page is on, so the transport bar has a button for its QR code.
    var offersPhoneCode: Bool

    @MainActor init(vm: PlaybackViewModel, video: Video, settings: AppSettings) {
        formats = vm.availableFormats
        selectedFormatID = vm.selectedFormat?.id
        audioTracks = vm.availableAudioTracks
        selectedAudioID = vm.selectedAudioTrack?.id
        systemAudioMenuListsTracks = vm.session.audio.audioSelectionGroup != nil
        captions = vm.availableCaptions
        selectedCaptionID = vm.selectedCaption?.id
        chapters = vm.chapters
        segmentMarkers = SegmentMarkerLayout.spans(for: vm.sponsorSegments, duration: vm.duration)
        segmentButton = vm.segmentButton
        canReturnToSkipped = vm.canReturnToSkipped
        hasNext = vm.hasNext
        hasPrevious = vm.hasPrevious
        statsVisible = vm.statsForNerdsVisible
        let playing = vm.currentVideo ?? video
        let current = vm.playerInfo?.video ?? playing
        description = vm.nextDescription ?? current.description ?? ""
        likeStatus = vm.likeStatus
        voteCounts = vm.voteCounts
        sleepTimerMinutes = vm.sleepTimerMinutes
        audioOnly = vm.isAudioOnlyMode
        queueShuffle = playing.isInQueue ? settings.queueShuffleEnabled : nil
        hasChannel = (current.channelId ?? playing.channelId)?.isEmpty == false
        subscribed = vm.subscribedToCurrentChannel
        watchLater = vm.hasAuthToken ? TVNativeWatchLaterState(of: playing) : nil
        upSkipsToNextChapter = settings.upSkipsToNextChapter
        upNextVideoId = vm.upNext?.video.id
        endScreenPickCount = vm.showsEndScreenBubble ? vm.endScreenCards.count : 0
        endScreenPick = vm.endScreenPick
        hasError = vm.error != nil
        offersPhoneCode = settings.phonePageEnabled
    }

    /// The state without what the transport bar's menus don't show: while it stays the same,
    /// the menus aren't rebuilt, which would close or move focus in one that is open.
    var menuState: TVNativePlayerState {
        var state = self
        state.segmentMarkers = []
        state.segmentButton = nil
        state.canReturnToSkipped = false  // rebuilt by `updateReturnItem`, never under an open menu
        state.description = ""
        state.upSkipsToNextChapter = false
        state.upNextVideoId = nil
        state.endScreenPickCount = 0
        state.endScreenPick = nil
        state.hasError = false
        return state
    }
}

/// The More menu's Watch Later item: Save, or Remove when this app knows the entry to remove.
enum TVNativeWatchLaterState: Equatable {
    case notSaved
    case saved(entryToken: String)
    /// Saved by this app in an earlier session: YouTube's entry token for it isn't known.
    case savedWithoutEntryToken

    @MainActor init(of video: Video, store: WatchLaterMembershipStore = .shared) {
        if let token = store.entryToken(for: video, listedInWatchLater: video.playlistId == PlaylistInfo.watchLaterID) {
            self = .saved(entryToken: token)
        } else {
            self = store.contains(video.id) ? .savedWithoutEntryToken : .notSaved
        }
    }
}

/// What the "More" menu does outside the view model (settings, navigation).
struct TVNativePlayerActions {
    var toggleAudioOnly: () -> Void
    var toggleQueueShuffle: () -> Void
    var openChannel: () -> Void
    /// A playlist or channel from an end card.
    var openPage: (PlayerPage) -> Void
    /// Settings › Remember Speed per Channel: saves the speeds after a pick in the speed menu.
    var saveChannelPlaybackSpeeds: @MainActor (_ speeds: [String: Double], _ names: [String: String]) -> Void
}
