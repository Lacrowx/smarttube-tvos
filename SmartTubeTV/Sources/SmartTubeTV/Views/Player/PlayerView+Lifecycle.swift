import AVFoundation
import AVKit
import SmartTubeCore
import SwiftUI
import UIKit
import os

private let swipeLog = CrashlyticsLogger(category: "Player")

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
            Text(vm.playerInfo?.video.title ?? video.title)
                .font(.caption)
                .opacity(0)  // visually invisible (including emoji), accessible
                .accessibilityIdentifier("player.titleLabel")
                .accessibilityLabel(vm.playerInfo?.video.title ?? video.title)
                // macOS AX prunes opacity-0 elements by default — force the element
                // into the accessibility tree so XCUITest can always read it.
                .accessibilityHidden(false)
                .allowsHitTesting(false)
            // Probe stream result — only present during single-method probe runs.
            // Exposes the stream type + max resolution so StreamMethodProbeUITests
            // can read it without needing to parse device logs.
            if let result = vm.probeStreamResult {
                Text(result)
                    .font(.caption)
                    .opacity(0)
                    .accessibilityIdentifier("player.probeStreamResult")
                    .accessibilityLabel(result)
                    .accessibilityHidden(false)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Full player body with lifecycle modifiers
    //
    // Extracted from body so the compiled symbol for `body` shrinks from ~16 KB to ~100 bytes.
    // All lifecycle wiring (onAppear, onChange, navigation, alerts) lives here
    // as its own compiled function, keeping the type tree out of PlayerView.body.
    var bodyWithLifecycleModifiers: some View {
        // Group branches by platform so each branch has its own type-inference scope.
        // Platform-specific toolbar and nav-bar modifiers live inside each branch to
        // avoid conditional-compilation mid-chain (not allowed outside @ViewBuilder).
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
            // Before loading: the first video's history, SponsorBlock and requests need them.
            vm.updateSettings(store.settings)
            vm.updateAuthToken(authService.accessToken)
            vm.persistCaptionLanguage = { store.settings.preferredCaptionLanguage = $0 }
            if let current = vm.currentVideo, vm.player.currentItem != nil {
                // Back from the channel page: keep the video autoplay or Next moved on to. Only
                // resume if it was playing, so an intentional pause is not overridden.
                swipeLog.notice("[PlayerView] back on \(current.id)")
                if vm.wasPlayingBeforeSuspend {
                    vm.resume()
                } else {
                    vm.reattach()
                }
            } else {
                vm.load(video: vm.currentVideo ?? video)
            }
            // After the settings: the channel's remembered speed needs them.
            vm.setPlaybackSpeed(vm.effectivePlaybackSpeed)
        }
        .onChange(of: store.settings) { _, settings in vm.updateSettings(settings) }
        .onDisappear {
            swipeLog.notice("[PlayerView] onDisappear id=\(video.id) isInBackground=\(isInBackground)")
            isVisible = false
            guard !isInBackground else { return }
            // The channel page pushed over the player keeps it; otherwise the cover was closed.
            if channelDestination != nil {
                vm.suspend()
            } else {
                vm.close()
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
        .navigationDestination(item: $channelDestination) { dest in
            ChannelView(channelId: dest.channelId, api: api)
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

}
