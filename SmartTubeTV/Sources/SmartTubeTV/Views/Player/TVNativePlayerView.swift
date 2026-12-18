import AVKit
import SmartTubeCore
import SwiftUI
import os

private let nativeLog = AppLogger(category: "NativePlayer")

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
    var skipSegment: SponsorSegment?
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
        skipSegment = vm.currentToastSegment
        hasNext = vm.hasNext
        hasPrevious = vm.hasPrevious
        statsVisible = vm.statsForNerdsVisible
        let current = vm.playerInfo?.video ?? video
        description = vm.nextDescription ?? current.description ?? ""
        likeStatus = vm.likeStatus
        voteCounts = vm.voteCounts
        sleepTimerMinutes = vm.sleepTimerMinutes
        audioOnly = vm.isAudioOnlyMode
        queueShuffle = current.playlistId == CurrentQueueStore.playlistID ? settings.queueShuffleEnabled : nil
        hasChannel = (current.channelId ?? video.channelId)?.isEmpty == false
        subscribed = vm.subscribedToCurrentChannel
        watchLater = vm.hasAuthToken ? TVNativeWatchLaterState(of: vm.currentVideo ?? video) : nil
        upSkipsToNextChapter = settings.upSkipsToNextChapter
        upNextVideoId = vm.upNext?.video.id
        endScreenPickCount = vm.showsEndScreenBubble ? vm.endScreenCards.count : 0
        endScreenPick = vm.endScreenPick
    }

    /// The state without what the transport bar's menus don't show: while it stays the same,
    /// the menus aren't rebuilt, which would close or move focus in one that is open.
    var menuState: TVNativePlayerState {
        var state = self
        state.segmentMarkers = []
        state.skipSegment = nil
        state.description = ""
        state.upSkipsToNextChapter = false
        state.upNextVideoId = nil
        state.endScreenPickCount = 0
        state.endScreenPick = nil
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
        if let token = store.entryToken(for: video, listedInWatchLater: video.playlistId == "WL") {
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
    var saveChannelPlaybackSpeeds: @MainActor ([String: Double]) -> Void
}

// MARK: - TVNativePlayerView

/// Apple's player (AVPlayerViewController) around the view model's AVPlayer. Decoding, stream
/// selection and the HLS proxies are untouched; only the controls change.
struct TVNativePlayerView: UIViewControllerRepresentable {
    let vm: PlaybackViewModel
    let state: TVNativePlayerState
    let actions: TVNativePlayerActions
    /// Shown (thumbnail + title) until the first item exists.
    let video: Video

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        TVScanStartCorrection.installOnce()
        let controller = AVPlayerViewController()
        controller.player = vm.player
        // AVKit's play/pause must not look like a stall to the view model (it would resume).
        vm.transportIsSystemOwned = true
        vm.saveChannelPlaybackSpeeds = actions.saveChannelPlaybackSpeeds
        vm.detachPlayerView = { [weak controller, weak coordinator = context.coordinator] in
            coordinator?.detach()
            controller?.player = nil
        }
        // PlayerDisplayMatcher owns Match Content and the HDR10 setting.
        controller.appliesPreferredDisplayCriteriaAutomatically = false
        // The system speed menu offers the app's speeds, including the in-between steps.
        controller.speeds = AppSettings.availableSpeeds.map { speed in
            AVPlaybackSpeed(rate: Float(speed), localizedName: speed.formatted(.number.locale(.appLanguage)) + "×")
        }

        // Captions, the loading placeholder, the title and stats sit under the transport bar.
        let model = context.coordinator.overlayModel
        Self.addOverlay(TVNativeContentOverlay(vm: vm, model: model, video: video), to: controller)
        Self.addOverlay(
            TVNativeControlsOverlay(vm: vm, model: model, video: video), to: controller, followsSafeArea: false)

        context.coordinator.attach(controller: controller, player: vm.player)
        #if DEBUG
        PlaybackDiagnosticsDump.schedule(vm: vm)
        #endif
        return controller
    }

    /// Fills the controller's content overlay view with `rootView`, under the transport bar.
    private static func addOverlay(
        _ rootView: some View, to controller: AVPlayerViewController, followsSafeArea: Bool = true
    ) {
        guard let content = controller.contentOverlayView else { return }
        let overlay = UIHostingController(rootView: rootView)
        if !followsSafeArea { overlay.safeAreaRegions = [] }
        overlay.view.backgroundColor = .clear
        overlay.view.isUserInteractionEnabled = false
        overlay.view.translatesAutoresizingMaskIntoConstraints = false
        controller.addChild(overlay)
        content.addSubview(overlay.view)
        NSLayoutConstraint.activate([
            overlay.view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            overlay.view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            overlay.view.topAnchor.constraint(equalTo: content.topAnchor),
            overlay.view.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        overlay.didMove(toParent: controller)
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        context.coordinator.apply(state, vm: vm, actions: actions, video: vm.currentVideo ?? video)
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.vm?.transportIsSystemOwned = false
        coordinator.vm?.saveChannelPlaybackSpeeds = nil
        coordinator.detach()
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, @preconcurrency AVPlayerViewControllerDelegate {
        let overlayModel = TVNativeOverlayModel()
        private let segmentStrip = TVSegmentMarkerStrip()
        fileprivate(set) weak var vm: PlaybackViewModel?
        private weak var controller: AVPlayerViewController?
        private weak var player: AVPlayer?
        private var itemObservation: NSKeyValueObservation?
        private var lastState: TVNativePlayerState?
        private var actions: TVNativePlayerActions?
        /// The playing video, for the Watch Later and playlist actions.
        private var video: Video?
        private var displayID: ObjectIdentifier?
        private var subtitleCheck: Task<Void, Never>?
        private var chapterShortcut: TVNativePressShortcut?
        /// Select for the end screen, the Up Next card and the skip button: one recognizer, as two
        /// on the same press run in no set order.
        private var selectShortcut: TVNativePressShortcut?
        /// What `selectShortcut` does, decided when the press starts (`selectAction`).
        private var selectTarget: (() -> Void)?
        /// Left and Right (clicks or swipes) highlight an end card, and so does the first Up or
        /// Down; Select opens it.
        private var endScreenShortcuts: [TVNativePressShortcut] = []
        private var focusObservation: Task<Void, Never>?
        /// Back closes Stats for Nerds before it closes the player.
        private var statsShortcut: TVNativePressShortcut?

        func attach(controller: AVPlayerViewController, player: AVPlayer) {
            self.controller = controller
            self.player = player
            displayID = ObjectIdentifier(controller)
            controller.delegate = self
            chapterShortcut = TVNativePressShortcut(.upArrow, on: controller.view) { [weak self] in
                guard let vm = self?.vm, vm.hasNextChapter else { return }
                nativeLog.notice("[native] Up → next chapter")
                vm.skipToNextChapter()
            }
            statsShortcut = TVNativePressShortcut(.menu, on: controller.view) { [weak self] in
                self?.vm?.toggleStatsForNerds()
            }
            // Also while the transport bar shows: the stats close before the controls do.
            statsShortcut?.receivesPress = { true }
            selectShortcut = TVNativePressShortcut(.select, on: controller.view) { [weak self] in
                self?.selectTarget?()
            }
            selectShortcut?.receivesPress = { [weak self] in
                guard let self else { return false }
                selectTarget = selectAction()
                return selectTarget != nil
            }
            attachEndScreenShortcuts(to: controller.view)
            focusObservation = Task { [weak self] in
                for await note in NotificationCenter.default.notifications(named: UIFocusSystem.didUpdateNotification) {
                    let context = note.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext
                    self?.focusMoved(to: context?.nextFocusedView)
                }
            }
            itemObservation = player.observe(\.currentItem, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.itemChanged() }
            }
        }

        func detach() {
            itemObservation = nil
            focusObservation?.cancel()
            subtitleCheck?.cancel()
            controller = nil
            if let displayID { PlayerDisplayMatcher.shared.release(displayID) }
        }

        func apply(
            _ state: TVNativePlayerState, vm: PlaybackViewModel, actions: TVNativePlayerActions, video: Video
        ) {
            self.vm = vm
            self.actions = actions
            self.video = video
            reportDisplay()
            guard state != lastState, let controller else { return }
            let previous = lastState
            lastState = state

            if previous?.menuState != state.menuState { rebuildMenus() }
            let countsAppeared = (previous?.voteCounts == nil) != (state.voteCounts == nil)
            if controller.customInfoViewControllers.isEmpty || previous?.description != state.description
                || countsAppeared
            {
                controller.customInfoViewControllers = infoControllers(for: state, vm: vm)
            }
            if previous?.chapters != state.chapters {
                TVNativeChapterMarkers.apply(state.chapters, to: player?.currentItem)
            }
            chapterShortcut?.isEnabled =
                state.upSkipsToNextChapter && !state.chapters.isEmpty && state.endScreenPickCount == 0
            selectShortcut?.isEnabled =
                state.endScreenPick != nil || state.upNextVideoId != nil || state.skipSegment != nil
            for shortcut in endScreenShortcuts { shortcut.isEnabled = state.endScreenPickCount > 0 }
            statsShortcut?.isEnabled = state.statsVisible
            segmentStrip.spans = state.segmentMarkers
            // AVKit may build or rebuild its progress bar at any time; a no-op while attached.
            segmentStrip.attach(in: controller.view)
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            willTransitionToVisibilityOfTransportBar visible: Bool,
            with coordinator: any AVPlayerViewControllerAnimationCoordinator
        ) {
            chapterShortcut?.transportBarVisible = visible
            overlayModel.transportBarVisible = visible
        }

        private func attachEndScreenShortcuts(to view: UIView) {
            for step in [-1, 1] {
                let move: () -> Void = { [weak self] in self?.vm?.moveEndScreenPick(by: step) }
                endScreenShortcuts.append(
                    TVNativePressShortcut(step < 0 ? .leftArrow : .rightArrow, on: view, action: move))
                endScreenShortcuts.append(
                    TVNativePressShortcut(swipe: step < 0 ? .left : .right, on: view, action: move))
            }
            for shortcut in endScreenShortcuts {
                shortcut.receivesPress = { [weak self] in self?.endScreenTakesPresses ?? false }
            }
            for isUp in [true, false] {
                let enterOrLeave: () -> Void = { [weak self] in self?.vm?.enterOrLeaveEndScreenCards() }
                let shortcuts = [
                    TVNativePressShortcut(isUp ? .upArrow : .downArrow, on: view, action: enterOrLeave),
                    TVNativePressShortcut(swipe: isUp ? .up : .down, on: view, action: enterOrLeave),
                ]
                for shortcut in shortcuts {
                    shortcut.receivesPress = { [weak self] in self?.endScreenTakesVerticalPress(isUp: isUp) ?? false }
                }
                endScreenShortcuts += shortcuts
            }
        }

        /// Up or Down leads onto the cards and off them again. Once the video has ended the bubble
        /// sits above the transport bar, so only Up leads to it: from the bar's buttons, and from the
        /// scrubber until the cards were left once, or Up would never reach the buttons.
        private func endScreenTakesVerticalPress(isUp: Bool) -> Bool {
            guard let vm else { return false }
            if vm.endScreenPick != nil { return endScreenTakesPresses }
            guard overlayModel.transportBarVisible else { return !vm.leftEndScreenCards }
            guard isUp, vm.playbackHasEnded else { return false }
            return overlayModel.focusedControl != nil || (videoOrScrubberFocused && !vm.leftEndScreenCards)
        }

        /// What Select does now, first match: opens the highlighted end card, plays the Up Next
        /// video, skips the segment. Nil leaves the press to AVKit.
        private func selectAction() -> (() -> Void)? {
            guard let vm, let state = lastState else { return nil }
            if state.endScreenPick != nil, endScreenTakesPresses {
                return { [weak self] in vm.chooseEndScreenPick { page in self?.actions?.openPage(page) } }
            }
            // AVKit shows the transport bar when the video ends, with the scrubber focused; a
            // focused button, tab or info-panel card keeps Select.
            if state.upNextVideoId != nil, state.endScreenPick == nil, videoOrScrubberFocused {
                return { vm.playUpNextNow() }
            }
            if state.skipSegment != nil, !overlayModel.transportBarVisible {
                return { vm.skipToastSegment() }
            }
            return nil
        }

        /// The end-screen bubble takes presses while the transport bar is hidden, and once the
        /// video has ended: AVKit then shows the bar with the scrubber focused, or keeps focus on
        /// the button it was on, from where Up highlights a card.
        private var endScreenTakesPresses: Bool {
            guard let vm else { return false }
            return !overlayModel.transportBarVisible
                || (vm.playbackHasEnded && (videoOrScrubberFocused || vm.endScreenPick != nil))
        }

        /// AVKit labels none of the transport bar's icon buttons; the overlay shows the focused
        /// one's name above it. Wider controls (the info panel's tabs, menu rows) show their own.
        private func focusMoved(to view: UIView?) {
            overlayModel.panelOverPlayer = controller?.presentedViewController != nil
            guard let view, let controller, view.isDescendant(of: controller.view) else {
                videoOrScrubberFocused = false
                overlayModel.focusedControl = nil
                return
            }
            videoOrScrubberFocused = view.bounds.width >= controller.view.bounds.width
            if !videoOrScrubberFocused { vm?.endScreenPick = nil }
            guard let overlay = controller.contentOverlayView, view.bounds.width <= Self.iconButtonMaxWidth,
                let label = view.accessibilityLabel, !label.isEmpty
            else {
                overlayModel.focusedControl = nil
                return
            }
            overlayModel.focusedControl = TVNativeFocusedControl(
                label: label, frame: view.convert(view.bounds, to: overlay))
        }

        private static let iconButtonMaxWidth: CGFloat = 140

        /// AVKit's full-width focus container: the video while the transport bar is hidden, the
        /// scrubber while it shows.
        private var videoOrScrubberFocused = false

        private func itemChanged() {
            let item = player?.currentItem
            if item != nil { overlayModel.hadItem = true }
            reportDisplay()
            if let lastState { TVNativeChapterMarkers.apply(lastState.chapters, to: item) }
            checkSubtitles(of: item)
        }

        /// Apple's Subtitles menu lists the item's subtitle renditions (YouTube's HLS has them).
        /// When there are some, the app's own Captions menu and captions step aside.
        private func checkSubtitles(of item: AVPlayerItem?) {
            subtitleCheck?.cancel()
            overlayModel.itemHasSubtitles = false
            rebuildMenus()
            guard let asset = item?.asset else { return }
            subtitleCheck = Task { [weak self] in
                let group = try? await asset.loadMediaSelectionGroup(for: .legible)
                guard !Task.isCancelled, let self else { return }
                self.overlayModel.itemHasSubtitles = group?.options.isEmpty == false
                self.rebuildMenus()
            }
        }

        private func reportDisplay() {
            guard let controller, let window = controller.view.window, let displayID else { return }
            PlayerDisplayMatcher.shared.show(player?.currentItem?.asset, in: window, from: displayID)
        }

        private func rebuildMenus() {
            guard let controller, let vm, let lastState, let actions else { return }
            controller.transportBarCustomMenuItems = menuItems(for: lastState, vm: vm, actions: actions)
        }

        // MARK: Transport bar menus

        private func menuItems(
            for state: TVNativePlayerState, vm: PlaybackViewModel, actions: TVNativePlayerActions
        ) -> [UIMenuElement] {
            let liked = state.likeStatus == .like
            var items: [UIMenuElement] = [
                UIAction(
                    title: Self.title(
                        liked ? String(localized: "Liked") : String(localized: "Like"), count: state.voteCounts?.likes),
                    image: UIImage(systemName: liked ? AppSymbol.thumbsUpFilled : AppSymbol.thumbsUp),
                    state: liked ? .on : .off
                ) { _ in vm.like() }
            ]
            if let captions = captionsMenu(for: state, vm: vm) { items.append(captions) }
            if let audio = audioLanguageMenu(for: state, vm: vm) { items.append(audio) }
            if let quality = qualityMenu(for: state, vm: vm) { items.append(quality) }
            items.append(moreMenu(for: state, vm: vm, actions: actions))
            return items
        }

        private func captionsMenu(for state: TVNativePlayerState, vm: PlaybackViewModel) -> UIMenu? {
            guard !state.captions.isEmpty, !overlayModel.itemHasSubtitles else { return nil }
            let off = UIAction(
                title: String(localized: "Off"), state: state.selectedCaptionID == nil ? .on : .off
            ) { _ in vm.selectCaption(nil) }
            let tracks = state.captions.sortedForMenu().map { track in
                UIAction(
                    title: track.menuTitle,
                    state: track.id == state.selectedCaptionID ? .on : .off
                ) { _ in vm.selectCaption(track) }
            }
            return UIMenu(
                title: String(localized: "Captions"), image: UIImage(systemName: AppSymbol.captions),
                options: .singleSelection,
                children: [off] + tracks)
        }

        /// Only when Apple's Audio menu can't list the languages (YouTube's per-language variant
        /// streams); otherwise there would be two audio menus.
        private func audioLanguageMenu(for state: TVNativePlayerState, vm: PlaybackViewModel) -> UIMenu? {
            guard state.audioTracks.count > 1, !state.systemAudioMenuListsTracks else { return nil }
            let tracks = state.audioTracks.sortedForPicker().map { track in
                UIAction(
                    title: track.isOriginal ? String(localized: "\(track.name) (Original)") : track.name,
                    state: track.id == state.selectedAudioID ? .on : .off
                ) { _ in vm.selectAudioTrack(track) }
            }
            return UIMenu(
                title: String(localized: "Audio Language"), image: UIImage(systemName: AppSymbol.audioLanguage),
                options: .singleSelection, children: tracks)
        }

        private func qualityMenu(for state: TVNativePlayerState, vm: PlaybackViewModel) -> UIMenu? {
            guard !state.formats.isEmpty else { return nil }
            let auto = UIAction(
                title: String(localized: "Auto"), state: state.selectedFormatID == nil ? .on : .off
            ) { _ in vm.selectFormat(nil) }
            let formats = state.formats.map { format in
                UIAction(title: format.qualityLabel, state: format.id == state.selectedFormatID ? .on : .off) { _ in
                    vm.selectFormat(format)
                }
            }
            return UIMenu(
                title: String(localized: "Quality"), image: UIImage(systemName: AppSymbol.quality),
                options: .singleSelection,
                children: [auto] + formats)
        }

        private func moreMenu(
            for state: TVNativePlayerState, vm: PlaybackViewModel, actions: TVNativePlayerActions
        ) -> UIMenu {
            let dislikeTitle =
                state.likeStatus == .dislike ? String(localized: "Disliked") : String(localized: "Dislike")
            var children: [UIMenuElement] = [
                navigationSection(for: state, vm: vm),
                UIAction(
                    title: dislikeTitle,
                    image: UIImage(systemName: AppSymbol.thumbsDown), state: state.likeStatus == .dislike ? .on : .off
                ) { _ in vm.dislike() },
            ]
            if state.hasChannel {
                children.append(
                    UIAction(
                        title: String(localized: "Go to Channel"), image: UIImage(systemName: AppSymbol.personCircle)
                    ) { _ in
                        actions.openChannel()
                    })
            }
            if let subscribed = state.subscribed {
                children.append(
                    UIAction(
                        title: subscribed ? String(localized: "Unsubscribe") : String(localized: "Subscribe"),
                        image: UIImage(systemName: subscribed ? AppSymbol.unsubscribe : AppSymbol.subscribe)
                    ) { _ in vm.toggleSubscription() })
            }
            if let watchLater = state.watchLater {
                children.append(watchLaterAction(watchLater))
                let saveToPlaylist = UIAction(
                    title: String(localized: "Save to Playlist…"), image: UIImage(systemName: AppSymbol.addToPlaylist)
                ) { [weak self] _ in self?.presentPlaylistPicker() }
                children.append(saveToPlaylist)
            }
            let sleepOff = UIAction(title: String(localized: "Off"), state: state.sleepTimerMinutes == nil ? .on : .off)
            { _ in
                vm.setSleepTimer(minutes: nil)
            }
            let sleepOptions = PlaybackViewModel.sleepTimerOptions.map { minutes in
                UIAction(
                    title: String(localized: "\(minutes) min"), state: state.sleepTimerMinutes == minutes ? .on : .off
                ) { _ in
                    vm.setSleepTimer(minutes: minutes)
                }
            }
            children.append(
                UIMenu(
                    title: String(localized: "Sleep Timer"), image: UIImage(systemName: AppSymbol.sleepTimer),
                    options: .singleSelection,
                    children: [sleepOff] + sleepOptions))
            children.append(
                UIAction(
                    title: String(localized: "Audio Only"), image: UIImage(systemName: AppSymbol.audioOnly),
                    state: state.audioOnly ? .on : .off
                ) { _ in actions.toggleAudioOnly() })
            if let shuffle = state.queueShuffle {
                children.append(
                    UIAction(
                        title: String(localized: "Shuffle Queue"), image: UIImage(systemName: AppSymbol.shuffle),
                        state: shuffle ? .on : .off
                    ) { _ in actions.toggleQueueShuffle() })
            }
            children.append(
                UIAction(
                    title: String(localized: "Stats for Nerds"), image: UIImage(systemName: AppSymbol.stats),
                    state: state.statsVisible ? .on : .off
                ) { _ in vm.toggleStatsForNerds() })
            return UIMenu(
                title: String(localized: "More"), image: UIImage(systemName: AppSymbol.more), children: children)
        }

        /// Previous and Next Video, Next Chapter and Comments, at the top of More.
        private func navigationSection(for state: TVNativePlayerState, vm: PlaybackViewModel) -> UIMenu {
            var items: [UIMenuElement] = []
            if state.hasPrevious {
                items.append(
                    UIAction(
                        title: String(localized: "Previous Video"), image: UIImage(systemName: AppSymbol.previousTrack)
                    ) { _ in
                        vm.playPrevious()
                    })
            }
            if state.hasNext {
                items.append(
                    UIAction(
                        title: String(localized: "Next Video"), image: UIImage(systemName: AppSymbol.nextTrack)
                    ) { _ in vm.playNext() })
            }
            if !state.chapters.isEmpty {
                // Jump straight to the next chapter without scrubbing (no-op in the last one).
                items.append(
                    UIAction(
                        title: String(localized: "Next Chapter"), image: UIImage(systemName: AppSymbol.nextChapter)
                    ) { _ in
                        vm.skipToNextChapter()
                    })
            }
            items.append(
                UIAction(
                    title: String(localized: "Comments"), image: UIImage(systemName: AppSymbol.comments)
                ) { [weak self] _ in self?.presentComments(startingAt: nil) })
            return UIMenu(options: .displayInline, children: items)
        }

        /// "Like · 12K"; just "Like" when the count isn't known.
        private static func title(_ action: String, count: Int?) -> String {
            guard let count else { return action }
            return "\(action) · \(CompactCount.format(count))"
        }

        // MARK: Watch Later and playlists

        private func watchLaterAction(_ watchLater: TVNativeWatchLaterState) -> UIAction {
            let image = UIImage(systemName: AppSymbol.watchLater)
            switch watchLater {
            case .notSaved:
                return UIAction(title: String(localized: "Save to Watch Later"), image: image) { [weak self] _ in
                    self?.saveToWatchLater()
                }
            case .saved(let entryToken):
                return UIAction(title: String(localized: "Remove from Watch Later"), image: image) { [weak self] _ in
                    self?.removeFromWatchLater(entryToken: entryToken)
                }
            case .savedWithoutEntryToken:
                // Removing needs the entry token; the Watch Later list has it.
                return UIAction(
                    title: String(localized: "Saved to Watch Later"), image: image, attributes: .disabled, state: .on
                ) { _ in }
            }
        }

        /// The same request and bookkeeping as the video card's "Save to Watch Later".
        private func saveToWatchLater() {
            guard let vm, let video else { return }
            Task { [weak self] in
                do {
                    try await WatchLaterMembershipStore.shared.save(video, api: vm.api)
                    self?.showNotice(String(localized: "Saved to Watch Later"))
                } catch {
                    nativeLog.error("[native] save to Watch Later failed: \(error.localizedDescription)")
                    self?.showNotice(String(localized: "Could Not Save"), error: error)
                }
            }
        }

        private func removeFromWatchLater(entryToken: String) {
            guard let vm, let video else { return }
            Task { [weak self] in
                do {
                    try await WatchLaterMembershipStore.shared.remove(video, entryToken: entryToken, api: vm.api)
                    self?.showNotice(String(localized: "Removed from Watch Later"))
                } catch {
                    nativeLog.error("[native] remove from Watch Later failed: \(error.localizedDescription)")
                    self?.showNotice(String(localized: "Could Not Remove"), error: error)
                }
            }
        }

        /// The video card's playlist picker, presented over the player (a SwiftUI sheet can't be:
        /// the player is UIKit's). Its blur keeps the video showing behind the list.
        private func presentPlaylistPicker() {
            guard let api = vm?.api, let video else { return }
            let page = UIHostingController<PlaylistPickerSheet?>(rootView: nil)
            page.rootView = PlaylistPickerSheet(
                mode: .save, video: video, sourcePlaylistId: nil, api: api,
                onFinished: { [weak self] result in
                    switch result {
                    case .success(let playlist):
                        let added = String(localized: "Added to Playlist")
                        self?.showNotice(added + ": " + playlist.title)
                    case .failure(let error):
                        nativeLog.error("[native] save to playlist failed: \(error.localizedDescription)")
                        self?.showNotice(
                            String(localized: "Could Not Add to Playlist"), error: error)
                    }
                },
                close: { [weak page] in
                    // Only this page: dismiss on a controller that isn't presented would close the player.
                    guard let page, page.presentingViewController != nil else { return }
                    page.dismiss(animated: true)
                })
            page.modalPresentationStyle = .blurOverFullScreen
            page.view.backgroundColor = .clear
            presentOverPlayer(page)
        }

        /// The result of a Watch Later or playlist action, in a toast over the video.
        private func showNotice(_ text: String, error: (any Error)? = nil) {
            overlayModel.notice = [text, error?.localizedDescription].compactMap { $0 }.joined(separator: ": ")
        }

        /// Presents `page` from the player once nothing else is: AVKit's info panel (or a closing
        /// menu) is a presented controller, and a controller presents one at a time. `presented`
        /// runs once `page` shows.
        private func presentOverPlayer(_ page: UIViewController, presented shown: (() -> Void)? = nil) {
            guard let controller else { return }
            guard let presented = controller.presentedViewController else {
                controller.present(page, animated: true, completion: shown)
                return
            }
            nativeLog.notice("[native] closes \(String(describing: type(of: presented))) to present")
            if presented.isBeingDismissed, let coordinator = presented.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { [weak controller] _ in
                    controller?.present(page, animated: true, completion: shown)
                }
            } else {
                presented.dismiss(animated: false) { [weak controller] in
                    controller?.present(page, animated: true, completion: shown)
                }
            }
        }

        // MARK: Info panel

        private func infoControllers(for state: TVNativePlayerState, vm: PlaybackViewModel) -> [UIViewController] {
            var controllers: [UIViewController] = []
            let related = UIHostingController(rootView: TVNativeRelatedView(vm: vm))
            related.title = String(localized: "Related")
            controllers.append(related)
            let description = UIHostingController(
                rootView: TVNativeDescriptionView(text: state.description, vm: vm))
            description.title = String(localized: "Description")
            controllers.append(description)
            for controller in controllers {
                controller.view.backgroundColor = .clear
                controller.preferredContentSize = CGSize(width: 1920, height: TVNativeInfoPanel.height)
            }
            return controllers
        }

        /// Comments from the transport bar's Comments button: a floating glass panel on the right,
        /// beside the playing video. Stays until Back or `TVCommentsPage.idleTimeout`.
        private func presentComments(startingAt comment: Comment?) {
            guard let controller, let vm, let videoId = vm.currentVideo?.id else { return }
            // Never a second comments page.
            var top: UIViewController = controller
            while let next = top.presentedViewController { top = next }
            guard !(top is UIHostingController<TVCommentsPage?>) else { return }
            let page = TVCommentsPanelController(rootView: nil)
            page.rootView = TVCommentsPage(
                comments: vm.comments, videoId: videoId, startingAt: comment
            ) { [weak page] in
                // Only this page: dismiss on a controller that isn't presented would close the player.
                guard let page, page.presentingViewController != nil else { return }
                page.dismiss(animated: true)
            }
            // However the panel goes: its Back, the idle timeout, UIKit's own dismissal while
            // nothing in it has focus, or another page taking its place.
            page.onDisappear = { [weak controller] in
                controller?.playbackControlsIncludeInfoViews = true
                controller?.showsPlaybackControls = true
            }
            // Over the video, which keeps playing beside the panel. Fades in: the panel isn't
            // a sheet coming up from the bottom.
            page.modalPresentationStyle = .overFullScreen
            page.modalTransitionStyle = .crossDissolve
            page.view.backgroundColor = .clear
            // AVKit's controls and info views stay hidden while the panel is open; hidden once it
            // shows, so a presentation UIKit drops leaves them alone.
            presentOverPlayer(page) { [weak controller] in
                controller?.playbackControlsIncludeInfoViews = false
                controller?.showsPlaybackControls = false
            }
        }
    }
}

/// The comments panel's controller, which reports its disappearance.
private final class TVCommentsPanelController: UIHostingController<TVCommentsPage?> {
    var onDisappear: (() -> Void)?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        onDisappear?()
    }
}

// MARK: - PlayerView wiring

extension PlayerView {
    /// Apple's player for the current video; the only player view on tvOS.
    var nativePlayer: some View {
        TVNativePlayerView(
            vm: vm,
            state: TVNativePlayerState(vm: vm, video: video, settings: store.settings),
            actions: TVNativePlayerActions(
                toggleAudioOnly: {
                    vm.toggleAudioOnlyLive()
                    store.settings.audioOnlyMode = vm.isAudioOnlyMode
                },
                toggleQueueShuffle: { store.settings.queueShuffleEnabled.toggle() },
                openChannel: {
                    let channelId = vm.playerInfo?.video.channelId ?? video.channelId
                    if let channelId, !channelId.isEmpty {
                        pageOverPlayer = .channel(id: channelId)
                    }
                },
                openPage: { page in pageOverPlayer = page },
                saveChannelPlaybackSpeeds: { speeds in store.settings.channelPlaybackSpeeds = speeds }
            ),
            video: video
        )
    }
}
