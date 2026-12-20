import AVFoundation
import AVKit
import SmartTubeCore
import SwiftUI
import UIKit
import os

private let swipeLog = AppLogger(category: "Player")

// MARK: - PlayerView Lifecycle
extension PlayerView {

    // MARK: - Title and back-button overlay
    //
    // Extracted from bodyWithLifecycleModifiers to keep the Swift type-checker from
    // timing out on the cumulative modifier chain in that var (compiler error:
    // "unable to type-check this expression in reasonable time").
    @ViewBuilder
    private var titleAndBackButtonOverlay: some View {
        HStack(spacing: 0) {
            Button {
                vm.stop()
                withAnimation(.none) { dismiss() }
            } label: {
                Color.clear.frame(width: 60, height: 60)
            }
            .accessibilityIdentifier("player.backButton")
            .buttonStyle(.plain)
            .focusable(false)
            Text(vm.displayTitle.isEmpty ? video.title : vm.displayTitle)
                .font(.caption)
                .opacity(0)  // visually invisible (including emoji), accessible
                .accessibilityIdentifier("player.titleLabel")
                .accessibilityLabel(vm.displayTitle.isEmpty ? video.title : vm.displayTitle)
                // Accessibility can prune opacity-0 elements — force the element
                // into the accessibility tree so XCUITest can always read it.
                .accessibilityHidden(false)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Full player body with lifecycle modifiers
    //
    // Lifecycle wiring (onAppear, onChange, navigation, alerts) lives here rather than in `body`.
    var bodyWithLifecycleModifiers: some View {
        Group {
            nativePlayer
                .ignoresSafeArea()
                .toolbar(.hidden, for: .tabBar)
        }
        // Always-visible title badge so XCUITest can read the current video title
        // without waiting for the controls overlay to be shown.
        // Also provides an always-accessible back button for UI automation.
        .overlay(alignment: .topLeading) {
            titleAndBackButtonOverlay
        }
        .onAppear {
            swipeLog.notice("[PlayerView] onAppear id=\(video.id)")
            isVisible = true
            services.phonePage.answers?.playerOpened(vm)
            // Before loading: the first video's history, SponsorBlock and requests need them.
            vm.updateSettings(store.settings)
            vm.updateAuthToken(authService.accessToken)
            vm.persistCaptionLanguage = { store.settings.preferredCaptionLanguage = $0 }
            vm.load(video: vm.currentVideo ?? video)
            // After the settings: the channel's remembered speed needs them.
            vm.setPlaybackSpeed(vm.effectivePlaybackSpeed)
        }
        .onChange(of: store.settings) { _, settings in vm.updateSettings(settings) }
        .onDisappear {
            swipeLog.notice("[PlayerView] onDisappear id=\(video.id) isInBackground=\(isInBackground)")
            isVisible = false
            guard !isInBackground else { return }
            vm.close()
        }
        .onChange(of: pageOverPlayer != nil) { _, pageShown in
            if pageShown {
                vm.suspend()
            } else {
                returnFromPage()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                isInBackground = true
                if isVisible { vm.handleBackground() }
            case .active:
                isInBackground = false
                if isVisible { vm.handleForeground() }
            default:
                break
            }
        }
        // A cover of its own, not a page pushed inside the player's cover: there Back closed the
        // player's cover (and the video with it) instead of popping back to the player. The
        // player stays on screen underneath, so it gets no onDisappear or onAppear for it.
        .fullScreenCover(item: $pageOverPlayer) { page in
            switch page {
            case .channel(let channelId):
                ChannelView(channelId: channelId, api: api)
                    .ownTVCardPresenter()
                    .presentationBackground(.background)
            case .playlist(let playlistId, let title):
                // Its own presenter, like a channel page's: a video plays over the player.
                PlaylistView(playlistId: playlistId, playlistTitle: title)
                    .presentsVideoPlayer()
                    .ownTVCardPresenter()
                    .presentationBackground(.background)
            }
        }
        // Intercept smarttube://seek/<seconds> links emitted by timestamp spans in
        // descriptions and comments, and forward them to the player seek function.
        .environment(
            \.openURL,
            OpenURLAction { url in
                if url.scheme == "smarttube", url.host == "seek",
                    let seconds = TimeInterval(url.lastPathComponent)
                {
                    vm.seek(to: seconds)
                    return .handled
                }
                return .systemAction
            })
    }

    /// Keeps the video autoplay or Next moved on to, and resumes only if it was playing, so an
    /// intentional pause is not overridden.
    private func returnFromPage() {
        if vm.restartLoadStoppedBySuspend() { return }
        guard let current = vm.currentVideo, vm.player.currentItem != nil else { return }
        swipeLog.notice("[PlayerView] back on \(current.id)")
        if vm.wasPlayingBeforeSuspend {
            vm.resume()
        } else {
            vm.reattach()
        }
    }
}
