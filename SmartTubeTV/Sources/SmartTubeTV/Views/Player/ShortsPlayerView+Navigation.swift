import SmartTubeCore
import SwiftUI
import UIKit
import os

extension ShortsPlayerView {

    // MARK: - Navigation

    /// `direction`: -1 = up, +1 = down.
    func performVerticalTransition(direction: CGFloat, action: @escaping () -> Void) {
        isTransitioning = true
        withAnimation(.easeIn(duration: 0.2)) {
            slideOffset = direction * screenHeight
        }
        transition = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            action()  // switch video, clears AVPlayer
            slideOffset = -direction * screenHeight
            withAnimation(.easeOut(duration: 0.25)) {
                slideOffset = 0
            }
            try? await Task.sleep(for: .milliseconds(270))
            isTransitioning = false
        }
    }

    /// At the end of a short the next one plays (unless playback stops there), not a related video inside
    /// the Shorts player: the player itself doesn't autoplay here (`loadVideo`).
    func advanceAfterEnd() {
        let next = currentIndex + 1
        guard store.settings.whenVideoEnds.playsRecommendation, !isTransitioning, next < videos.count else { return }
        performVerticalTransition(direction: -1) { goTo(next) }
    }

    func goTo(_ index: Int) {
        guard index >= 0, index < videos.count else { return }

        currentIndex = index
        loadVideo(at: index)

        if index >= videos.count - 2 {
            loadMoreIfNeeded()
        }
        let lookahead = videos[(index + 1)..<min(index + 3, videos.count)].map(\.id)
        if !lookahead.isEmpty {
            let token = authService.accessToken
            let cats = store.settings.activeSponsorCategories
            let deArrowEnabled = store.settings.deArrowEnabled
            Task(priority: .background) {
                for videoId in lookahead {
                    await VideoPreloadCache.shared.prefetch(
                        videoId: videoId,
                        sponsorCategories: cats,
                        authToken: token,
                        deArrowEnabled: deArrowEnabled,
                        priority: .speculative
                    )
                }
            }
        }
    }

    func loadMoreIfNeeded() {
        guard !isUITestRun else { return }
        guard !isFetchingMore else { return }
        isFetchingMore = true
        let existingIDs = Set(videos.map(\.id))
        Task { @MainActor in
            defer { isFetchingMore = false }
            guard let group = try? await api.fetchShorts() else { return }
            let newVideos = group.videos.filter { !existingIDs.contains($0.id) }
            guard !newVideos.isEmpty else { return }
            videos.append(contentsOf: newVideos)
        }
    }

    func loadVideo(at index: Int) {
        let video = videos[index]
        AppLogger.logIntendedVideo(id: video.id, title: video.title)
        var settings = store.settings
        // `advanceAfterEnd` plays the next short instead.
        if settings.whenVideoEnds.playsRecommendation { settings.whenVideoEnds = .stop }
        vm.updateSettings(settings)
        vm.playsPlayNextPickAtEnd = false
        vm.updateAuthToken(authService.accessToken)
        vm.load(video: video)
        vm.setPlaybackSpeed(store.settings.playbackSpeed)
    }

}
