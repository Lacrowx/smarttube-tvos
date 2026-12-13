#if os(tvOS)
import AVKit
import SmartTubeIOSCore
import SwiftUI
import os

private let nativeLog = CrashlyticsLogger(category: "NativePlayer")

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

    @MainActor init(vm: PlaybackViewModel, video: Video, settings: AppSettings) {
        formats = vm.availableFormats
        selectedFormatID = vm.selectedFormat?.id
        audioTracks = vm.availableAudioTracks
        selectedAudioID = vm.selectedAudioTrack?.id
        systemAudioMenuListsTracks = vm.audioManager.audioSelectionGroup != nil
        captions = vm.availableCaptions
        selectedCaptionID = vm.selectedCaption?.id
        chapters = vm.chapters
        segmentMarkers = SegmentMarkerLayout.spans(for: vm.sponsorSegments, duration: vm.duration)
        skipSegment = vm.currentToastSegment
        hasNext = vm.hasNext
        hasPrevious = vm.hasPrevious
        statsVisible = vm.statsForNerdsVisible
        let current = vm.playerInfo?.video ?? video
        description = current.description ?? ""
        likeStatus = vm.likeStatus
        voteCounts = vm.voteCounts
        sleepTimerMinutes = vm.sleepTimerMinutes
        audioOnly = vm.isAudioOnlyMode
        queueShuffle = current.playlistId == CurrentQueueStore.playlistID ? settings.queueShuffleEnabled : nil
        hasChannel = (current.channelId ?? video.channelId)?.isEmpty == false
        subscribed = vm.subscribedToCurrentChannel
        watchLater = vm.hasAuthToken ? TVNativeWatchLaterState(of: vm.currentVideo ?? video) : nil
        upSkipsToNextChapter = settings.upSkipsToNextChapter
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
        let controller = AVPlayerViewController()
        controller.player = vm.player
        // AVKit's play/pause must not look like a stall to the view model (it would resume).
        vm.transportIsSystemOwned = true
        vm.saveChannelPlaybackSpeeds = actions.saveChannelPlaybackSpeeds
        // PlayerDisplayMatcher owns Match Content and the HDR10 setting.
        controller.appliesPreferredDisplayCriteriaAutomatically = false
        // The system speed menu offers the app's speeds, including the in-between steps.
        controller.speeds = AppSettings.availableSpeeds.map { speed in
            AVPlaybackSpeed(rate: Float(speed), localizedName: speed.formatted() + "×")
        }

        // Captions, the loading placeholder and stats sit under the transport bar.
        let overlay = UIHostingController(
            rootView: TVNativeContentOverlay(vm: vm, model: context.coordinator.overlayModel, video: video))
        overlay.view.backgroundColor = .clear
        overlay.view.isUserInteractionEnabled = false
        overlay.view.translatesAutoresizingMaskIntoConstraints = false
        if let content = controller.contentOverlayView {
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

        context.coordinator.attach(controller: controller, player: vm.player)
        #if DEBUG
        PlaybackDiagnosticsDump.schedule(vm: vm)
        #endif
        return controller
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
        private var skipShortcut: TVNativePressShortcut?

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
            skipShortcut = TVNativePressShortcut(.select, on: controller.view) { [weak self] in
                self?.vm?.skipToastSegment()
            }
            itemObservation = player.observe(\.currentItem, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.itemChanged() }
            }
        }

        func detach() {
            itemObservation = nil
            subtitleCheck?.cancel()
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

            rebuildMenus()
            let countsAppeared = (previous?.voteCounts == nil) != (state.voteCounts == nil)
            if controller.customInfoViewControllers.isEmpty || previous?.description != state.description
                || countsAppeared
            {
                controller.customInfoViewControllers = infoControllers(for: state, vm: vm)
            }
            if previous?.chapters != state.chapters {
                TVNativeChapterMarkers.apply(state.chapters, to: player?.currentItem)
            }
            chapterShortcut?.isEnabled = state.upSkipsToNextChapter && !state.chapters.isEmpty
            skipShortcut?.isEnabled = state.skipSegment != nil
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
            skipShortcut?.transportBarVisible = visible
            overlayModel.transportBarVisible = visible
        }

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
            var items: [UIMenuElement] = []
            if state.hasPrevious {
                items.append(
                    UIAction(title: "Previous Video", image: UIImage(systemName: AppSymbol.previousTrack)) { _ in
                        vm.playPrevious()
                    })
            }
            if state.hasNext {
                items.append(
                    UIAction(title: "Next Video", image: UIImage(systemName: AppSymbol.nextTrack)) { _ in
                        vm.playNext()
                    })
            }
            if !state.chapters.isEmpty {
                // Jump straight to the next chapter without scrubbing (no-op in the last one).
                items.append(
                    UIAction(title: "Next Chapter", image: UIImage(systemName: AppSymbol.nextChapter)) { _ in
                        vm.skipToNextChapter()
                    })
            }
            items.append(
                UIAction(title: "Comments", image: UIImage(systemName: AppSymbol.comments)) { [weak self] _ in
                    self?.presentComments(startingAt: nil)
                })
            if let captions = captionsMenu(for: state, vm: vm) { items.append(captions) }
            if let audio = audioLanguageMenu(for: state, vm: vm) { items.append(audio) }
            if let quality = qualityMenu(for: state, vm: vm) { items.append(quality) }
            items.append(moreMenu(for: state, vm: vm, actions: actions))
            return items
        }

        private func captionsMenu(for state: TVNativePlayerState, vm: PlaybackViewModel) -> UIMenu? {
            guard !state.captions.isEmpty, !overlayModel.itemHasSubtitles else { return nil }
            let off = UIAction(title: "Off", state: state.selectedCaptionID == nil ? .on : .off) { _ in
                vm.selectCaption(nil)
            }
            let tracks = state.captions.sortedForMenu().map { track in
                UIAction(
                    title: track.menuTitle,
                    state: track.id == state.selectedCaptionID ? .on : .off
                ) { _ in vm.selectCaption(track) }
            }
            return UIMenu(
                title: "Captions", image: UIImage(systemName: AppSymbol.captions), options: .singleSelection,
                children: [off] + tracks)
        }

        /// Only when Apple's Audio menu can't list the languages (YouTube's per-language variant
        /// streams); otherwise there would be two audio menus.
        private func audioLanguageMenu(for state: TVNativePlayerState, vm: PlaybackViewModel) -> UIMenu? {
            guard state.audioTracks.count > 1, !state.systemAudioMenuListsTracks else { return nil }
            let tracks = state.audioTracks.sortedForPicker().map { track in
                UIAction(
                    title: track.isOriginal ? "\(track.name) (Original)" : track.name,
                    state: track.id == state.selectedAudioID ? .on : .off
                ) { _ in vm.selectAudioTrack(track) }
            }
            return UIMenu(
                title: "Audio Language", image: UIImage(systemName: AppSymbol.audioLanguage),
                options: .singleSelection, children: tracks)
        }

        private func qualityMenu(for state: TVNativePlayerState, vm: PlaybackViewModel) -> UIMenu? {
            guard !state.formats.isEmpty else { return nil }
            let auto = UIAction(title: "Auto", state: state.selectedFormatID == nil ? .on : .off) { _ in
                vm.selectFormat(nil)
            }
            let formats = state.formats.map { format in
                UIAction(title: format.qualityLabel, state: format.id == state.selectedFormatID ? .on : .off) { _ in
                    vm.selectFormat(format)
                }
            }
            return UIMenu(
                title: "Quality", image: UIImage(systemName: AppSymbol.quality), options: .singleSelection,
                children: [auto] + formats)
        }

        private func moreMenu(
            for state: TVNativePlayerState, vm: PlaybackViewModel, actions: TVNativePlayerActions
        ) -> UIMenu {
            let likeTitle = state.likeStatus == .like ? "Liked" : "Like"
            let dislikeTitle = state.likeStatus == .dislike ? "Disliked" : "Dislike"
            var children: [UIMenuElement] = [
                UIAction(
                    title: Self.title(likeTitle, count: state.voteCounts?.likes),
                    image: UIImage(systemName: AppSymbol.thumbsUp), state: state.likeStatus == .like ? .on : .off
                ) { _ in vm.like() },
                UIAction(
                    title: dislikeTitle,
                    image: UIImage(systemName: AppSymbol.thumbsDown), state: state.likeStatus == .dislike ? .on : .off
                ) { _ in vm.dislike() },
            ]
            if state.hasChannel {
                children.append(
                    UIAction(title: "Go to Channel", image: UIImage(systemName: AppSymbol.personCircle)) { _ in
                        actions.openChannel()
                    })
            }
            if let subscribed = state.subscribed {
                children.append(
                    UIAction(
                        title: subscribed ? "Unsubscribe" : "Subscribe",
                        image: UIImage(systemName: subscribed ? AppSymbol.unsubscribe : AppSymbol.subscribe)
                    ) { _ in vm.toggleSubscription() })
            }
            if let watchLater = state.watchLater {
                children.append(watchLaterAction(watchLater))
                let saveToPlaylist = UIAction(
                    title: "Save to Playlist…", image: UIImage(systemName: AppSymbol.addToPlaylist)
                ) { [weak self] _ in self?.presentPlaylistPicker() }
                children.append(saveToPlaylist)
            }
            let sleepOff = UIAction(title: "Off", state: state.sleepTimerMinutes == nil ? .on : .off) { _ in
                vm.setSleepTimer(minutes: nil)
            }
            let sleepOptions = PlaybackViewModel.sleepTimerOptions.map { minutes in
                UIAction(title: "\(minutes) min", state: state.sleepTimerMinutes == minutes ? .on : .off) { _ in
                    vm.setSleepTimer(minutes: minutes)
                }
            }
            children.append(
                UIMenu(
                    title: "Sleep Timer", image: UIImage(systemName: AppSymbol.sleepTimer), options: .singleSelection,
                    children: [sleepOff] + sleepOptions))
            children.append(
                UIAction(
                    title: "Audio Only", image: UIImage(systemName: AppSymbol.audioOnly),
                    state: state.audioOnly ? .on : .off
                ) { _ in actions.toggleAudioOnly() })
            if let shuffle = state.queueShuffle {
                children.append(
                    UIAction(
                        title: "Shuffle Queue", image: UIImage(systemName: AppSymbol.shuffle),
                        state: shuffle ? .on : .off
                    ) { _ in actions.toggleQueueShuffle() })
            }
            children.append(
                UIAction(
                    title: "Stats for Nerds", image: UIImage(systemName: AppSymbol.stats),
                    state: state.statsVisible ? .on : .off
                ) { _ in vm.toggleStatsForNerds() })
            return UIMenu(title: "More", image: UIImage(systemName: AppSymbol.more), children: children)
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
                return UIAction(title: "Save to Watch Later", image: image) { [weak self] _ in
                    self?.saveToWatchLater()
                }
            case .saved(let entryToken):
                return UIAction(title: "Remove from Watch Later", image: image) { [weak self] _ in
                    self?.removeFromWatchLater(entryToken: entryToken)
                }
            case .savedWithoutEntryToken:
                // Removing needs the entry token; the Watch Later list has it.
                return UIAction(title: "Saved to Watch Later", image: image, attributes: .disabled, state: .on) { _ in }
            }
        }

        /// The same request and bookkeeping as the video card's "Save to Watch Later".
        private func saveToWatchLater() {
            guard let vm, let video else { return }
            Task { [weak self] in
                do {
                    try await WatchLaterMembershipStore.shared.save(video, api: vm.api)
                    self?.showNotice(
                        title: String(localized: "Saved to Watch Later", bundle: .module),
                        message: String(
                            localized: "\"\(video.title)\" was added to your Watch Later playlist.", bundle: .module))
                } catch {
                    nativeLog.error("[native] save to Watch Later failed: \(error.localizedDescription)")
                    self?.showNotice(
                        title: String(localized: "Could Not Save", bundle: .module),
                        message: error.localizedDescription)
                }
            }
        }

        private func removeFromWatchLater(entryToken: String) {
            guard let vm, let video else { return }
            Task { [weak self] in
                do {
                    try await WatchLaterMembershipStore.shared.remove(video, entryToken: entryToken, api: vm.api)
                    self?.showNotice(
                        title: String(localized: "Removed from Watch Later", bundle: .module),
                        message: String(
                            localized: "\"\(video.title)\" was removed from your Watch Later playlist.",
                            bundle: .module))
                } catch {
                    nativeLog.error("[native] remove from Watch Later failed: \(error.localizedDescription)")
                    self?.showNotice(
                        title: String(localized: "Could Not Remove", bundle: .module),
                        message: error.localizedDescription)
                }
            }
        }

        /// The video card's playlist picker, presented over the player (a SwiftUI sheet can't be:
        /// the player is UIKit's). Its blur keeps the video showing behind the list.
        private func presentPlaylistPicker() {
            guard let vm, let video else { return }
            let page = UIHostingController<PlaylistPickerSheet?>(rootView: nil)
            page.rootView = PlaylistPickerSheet(
                mode: .save, video: video, sourcePlaylistId: nil, api: vm.api,
                onFinished: { [weak self] result in
                    switch result {
                    case .success(let playlist):
                        self?.showNotice(
                            title: String(localized: "Added to Playlist", bundle: .module),
                            message: String(
                                localized: "\"\(video.title)\" was added to \"\(playlist.title)\".",
                                bundle: .module))
                    case .failure(let error):
                        nativeLog.error("[native] save to playlist failed: \(error.localizedDescription)")
                        self?.showNotice(
                            title: String(localized: "Could Not Add to Playlist", bundle: .module),
                            message: error.localizedDescription)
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

        /// The result of a Watch Later or playlist action, as the video card shows it.
        private func showNotice(title: String, message: String) {
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK", bundle: .module), style: .default))
            presentOverPlayer(alert)
        }

        /// Presents `page` from the player once nothing else is: AVKit's info panel (or a closing
        /// menu) is a presented controller, and a controller presents one at a time.
        private func presentOverPlayer(_ page: UIViewController) {
            guard let controller else { return }
            guard let presented = controller.presentedViewController else {
                controller.present(page, animated: true)
                return
            }
            nativeLog.notice("[native] closes \(String(describing: type(of: presented))) to present")
            // The comments panel hid AVKit's controls and gives them back in its own close, which
            // closing it from here skips.
            if presented is UIHostingController<TVCommentsPage?> {
                controller.playbackControlsIncludeInfoViews = true
                controller.showsPlaybackControls = true
            }
            if presented.isBeingDismissed, let coordinator = presented.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { [weak controller] _ in
                    controller?.present(page, animated: true)
                }
            } else {
                presented.dismiss(animated: false) { [weak controller] in
                    controller?.present(page, animated: true)
                }
            }
        }

        // MARK: Info panel

        private func infoControllers(for state: TVNativePlayerState, vm: PlaybackViewModel) -> [UIViewController] {
            var controllers: [UIViewController] = []
            let related = UIHostingController(rootView: TVNativeRelatedView(vm: vm))
            related.title = "Related"
            controllers.append(related)
            if !state.description.isEmpty || state.voteCounts != nil {
                let description = UIHostingController(
                    rootView: TVNativeDescriptionView(text: state.description, vm: vm))
                description.title = "Description"
                controllers.append(description)
            }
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
            let page = UIHostingController<TVCommentsPage?>(rootView: nil)
            page.rootView = TVCommentsPage(
                comments: vm.comments, videoId: videoId, startingAt: comment
            ) { [weak page, weak controller] in
                // Only this page: dismiss on a controller that isn't presented would close the player.
                guard let page, page.presentingViewController != nil else { return }
                page.dismiss(animated: true)
                controller?.playbackControlsIncludeInfoViews = true
                controller?.showsPlaybackControls = true
            }
            // Over the video, which keeps playing beside the panel. Fades in: the panel isn't
            // a sheet coming up from the bottom.
            page.modalPresentationStyle = .overFullScreen
            page.modalTransitionStyle = .crossDissolve
            page.view.backgroundColor = .clear
            // AVKit's controls stay hidden while the panel is open. Anything AVKit presents over
            // the player (its info panel) doesn't hide with them: it's closed first.
            controller.showsPlaybackControls = false
            if let infoPanel = controller.presentedViewController {
                nativeLog.notice("[native] comments panel closes \(String(describing: type(of: infoPanel)))")
                infoPanel.dismiss(animated: false) { [weak controller] in
                    controller?.present(page, animated: true)
                }
            } else {
                // Not presented after all: take the info views away until the panel closes.
                nativeLog.notice("[native] comments panel: AVKit presents nothing to close")
                controller.playbackControlsIncludeInfoViews = false
                controller.present(page, animated: true)
            }
        }
    }
}

// MARK: - Content overlay

/// What the content overlay needs from AVKit that the view model doesn't track.
@MainActor @Observable
final class TVNativeOverlayModel {
    /// The player has had an item: the loading placeholder (thumbnail + title) is done.
    var hadItem = false
    /// The current item has subtitle renditions, shown by Apple's Subtitles menu instead of
    /// the app's own captions.
    var itemHasSubtitles = false
    /// Apple's controls are on screen: Select belongs to them, so the Skip button hides.
    var transportBarVisible = false
}

/// The custom info panel tabs' height (Related, Description).
enum TVNativeInfoPanel {
    static let height: CGFloat = 400
}

/// Drawn in AVPlayerViewController's contentOverlayView: under the transport bar, over the video.
private struct TVNativeContentOverlay: View {
    let vm: PlaybackViewModel
    let model: TVNativeOverlayModel
    let video: Video

    var body: some View {
        ZStack {
            // Until the first item: the video's thumbnail and title. AVKit draws the only spinner
            // (it shows one even before the player has an item).
            if !model.hadItem {
                loadingPlaceholder
            }
            if let error = vm.error {
                // Text over video: the regular glass variant keeps it legible.
                Text(message(for: error))
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 1100)
                    .padding(.horizontal, 32)
                    .padding(.vertical, 20)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
            }
            if let cue = vm.currentCaptionCue, !model.itemHasSubtitles {
                CaptionCueView(text: cue.text)
                    .padding(.bottom, 40)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            // A "show Skip button" segment. Not focusable and not one of AVKit's contextual actions:
            // those take focus, and with it every press but Select. Select is `skipShortcut`.
            if vm.currentToastSegment != nil, !model.transportBarVisible {
                Text("Skip")
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 56)
                    .padding(.vertical, 16)
                    .glassEffect(.regular, in: Capsule())
                    // In the safe area, which AVKit shrinks to keep clear of its own controls.
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            if vm.statsForNerdsVisible {
                StatsForNerdsOverlay(snapshot: vm.statsSnapshot)
            }
            titleBlock
                .opacity(showsTitle ? 1 : 0)
                .animation(.easeInOut(duration: 0.35), value: showsTitle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Title, channel and age

    /// With Apple's controls (the transport bar and its tabs): they fade out as the video plays
    /// on, and this goes with them.
    private var showsTitle: Bool { model.transportBarVisible && model.hadItem && vm.error == nil }

    /// The video playing now: this view is built once, with the video the player opened with,
    /// and autoplay or the queue moves on from it.
    private var current: Video { vm.currentVideo ?? video }

    private var title: String {
        vm.playerInfo?.video.title ?? OriginalTitles.shared.cached(current.id) ?? current.title
    }

    /// "Channel · 3 days ago"; a live or upcoming stream has no age.
    private var channelAndAge: String {
        let channel = vm.playerInfo?.video.channelTitle ?? current.channelTitle
        let isLive = vm.playerInfo?.video.isLive ?? current.isLive
        let published = isLive || current.isUpcoming ? nil : (current.publishedAt ?? vm.publishedAt)
        return [channel, published.flatMap { VideoAge.label(publishedAt: $0) }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Top left, over a shade that keeps white text readable on a bright video.
    private var titleBlock: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 320)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .lineLimit(2)
                if !channelAndAge.isEmpty {
                    Text(channelAndAge)
                        .font(.callout.weight(.medium))
                        .opacity(0.85)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.6), radius: 6, y: 2)
            // The left half: a long title wraps instead of running across the picture.
            .frame(maxWidth: 960, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(!showsTitle)
    }

    /// A network block says what to do next (sign in, or send a website sign-in).
    private func message(for error: any Error) -> String {
        if let apiError = error as? APIError, case .ipBlocked = apiError {
            return PlaybackBlockGuidance.message(
                signedIn: vm.hasAuthToken, hasWebSession: WebSession.storedSAPISID() != nil)
        }
        return error.localizedDescription
    }

    private var loadingPlaceholder: some View {
        ZStack {
            // The feed's thumbnail is already cached and shows at once; the 1280×720 one
            // replaces it when it arrives.
            ZStack {
                AsyncImage(url: video.thumbnailURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.black
                }
                TVHighResThumbnail(
                    urls: [video.maxResThumbnailURL].compactMap { $0 } + video.highResThumbnailFallbackURLs)
            }
            .overlay(Color.black.opacity(0.55))
            .ignoresSafeArea()
            let title = vm.playerInfo?.video.title ?? OriginalTitles.shared.cached(video.id) ?? video.title
            if !title.isEmpty {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: 1200)
                    .padding(.top, 220)  // below AVKit's centred spinner
            }
        }
    }
}

/// Tries `urls` in order (maxresdefault 404s for videos not uploaded in HD) and shows the first
/// that loads; nothing until then.
struct TVHighResThumbnail: View {
    let urls: [URL]
    @State private var index = 0

    var body: some View {
        if index < urls.count {
            AsyncImage(url: urls[index]) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    Color.clear.onAppear { index += 1 }
                default:
                    Color.clear
                }
            }
        }
    }
}

// MARK: - Info panel tabs

private struct TVNativeDescriptionView: View {
    let text: String
    let vm: PlaybackViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Read from the view model so a vote updates the tab in place.
                if let likes = vm.voteCounts?.likes {
                    TVNativeVoteCountsRow(likes: likes)
                }
                if !text.isEmpty {
                    Text(text)
                        .font(.callout)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(40)
        }
        .frame(height: TVNativeInfoPanel.height)
        .clipped()
        .focusable()
    }
}

/// The like count (thumbs up 12K) above the description.
private struct TVNativeVoteCountsRow: View {
    let likes: Int

    var body: some View {
        Label(CompactCount.format(likes), systemImage: AppSymbol.thumbsUp)
            .accessibilityLabel(Text("\(likes) likes"))
            .font(.callout.weight(.semibold))
            .foregroundStyle(.secondary)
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
                        channelDestination = ChannelDestination(channelId: channelId)
                    }
                },
                saveChannelPlaybackSpeeds: { speeds in store.settings.channelPlaybackSpeeds = speeds }
            ),
            video: video
        )
    }
}
#endif
