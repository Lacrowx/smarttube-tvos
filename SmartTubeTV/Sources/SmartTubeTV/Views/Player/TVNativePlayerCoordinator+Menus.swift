import SmartTubeCore
import UIKit

// MARK: - Transport bar menus

extension TVNativePlayerView.Coordinator {
    func menuItems(
        for state: TVNativePlayerState, vm: PlaybackViewModel, actions: TVNativePlayerActions
    ) -> [UIMenuElement] {
        let liked = state.likeStatus == .like
        var items: [UIMenuElement] = []
        // First, where Up from the scrubber goes.
        if state.canReturnToSkipped {
            items.append(
                UIAction(
                    title: String(localized: "Undo Skip"), image: UIImage(systemName: AppSymbol.undoSkip)
                ) { _ in vm.press(.goBack) })
        }
        items.append(
            UIAction(
                title: Self.title(
                    liked ? String(localized: "Liked") : String(localized: "Like"), count: state.voteCounts?.likes),
                image: UIImage(systemName: liked ? AppSymbol.thumbsUpFilled : AppSymbol.thumbsUp),
                state: liked ? .on : .off
            ) { _ in vm.like() })
        if let captions = captionsMenu(for: state, vm: vm) { items.append(captions) }
        if let audio = audioLanguageMenu(for: state, vm: vm) { items.append(audio) }
        if let quality = qualityMenu(for: state, vm: vm) { items.append(quality) }
        if state.offersPhoneCode {
            let icon = UIImage(systemName: AppSymbol.qrcode)
            items.append(
                UIAction(title: String(localized: "Open on Phone"), image: icon) { [weak self] _ in
                    self?.presentPhoneCode()
                })
        }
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
        children.append(sleepTimerMenu(for: state, vm: vm))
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

    private func sleepTimerMenu(for state: TVNativePlayerState, vm: PlaybackViewModel) -> UIMenu {
        let off = UIAction(
            title: String(localized: "Off"), state: state.sleepTimerMinutes == nil ? .on : .off
        ) { _ in vm.setSleepTimer(minutes: nil) }
        let options = PlaybackViewModel.sleepTimerOptions.map { minutes in
            UIAction(
                title: String(localized: "\(minutes) min"), state: state.sleepTimerMinutes == minutes ? .on : .off
            ) { _ in vm.setSleepTimer(minutes: minutes) }
        }
        return UIMenu(
            title: String(localized: "Sleep Timer"), image: UIImage(systemName: AppSymbol.sleepTimer),
            options: .singleSelection,
            children: [off] + options)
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

    // MARK: Watch Later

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

    private func saveToWatchLater() {
        guard let vm, let video else { return }
        Task { show(await PlaylistActions(api: vm.api).saveToWatchLater(video)) }
    }

    private func removeFromWatchLater(entryToken: String) {
        guard let vm, let video else { return }
        Task { show(await PlaylistActions(api: vm.api).removeFromWatchLater(video, entryToken: entryToken)) }
    }
}
