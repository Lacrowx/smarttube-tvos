import AVFoundation
import AVKit
import SmartTubeCore
import SwiftUI
import UIKit
import os

// MARK: - PlayerView
//
// Full-screen video player.  Wraps AVKit's `VideoPlayer` and overlays
// custom controls, chapter markers, and SponsorBlock skip toasts.
// On tvOS it shows Apple's player instead (`nativePlayer`, TVNativePlayerView.swift).
// Mirrors the Android `PlaybackFragment`.

public struct PlayerView: View {
    public let video: Video
    @State var vm: PlaybackViewModel
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.dismiss) var dismiss
    @Environment(SettingsStore.self) var store
    @Environment(AuthService.self) var authService
    @State var showSpeedPicker = false
    @State var showQualityPicker = false
    @State var showCaptionPicker = false
    @State var showAudioTrackPicker = false
    @State var showSleepTimerPicker = false
    @State var showMoreMenu = false
    @State var moreMenuContentHeight: CGFloat = 0
    @State var showDescriptionSheet = false
    @State var showCommentsSheet = false
    @State var slideOffset: CGFloat = 0
    @State var isTransitioning = false
    @State var channelDestination: ChannelDestination?
    /// True while the app is backgrounded. Prevents `onDisappear` from calling
    /// `suspend()` when iOS fires it as a side-effect of backgrounding rather
    /// than actual navigation away from the player.
    @State var isInBackground = false
    /// True while this PlayerView instance is the top-most visible view.
    /// Guards scenePhase handlers so only the visible instance calls handleForeground/handleBackground,
    /// preventing ghost VMs from resuming audio when a new PlayerView is pushed on top.
    @State var isVisible = false
    /// Drives the quality-change toast shown after the user picks a resolution.
    @State var qualityToastMessage: String?

    /// Scales player control icon sizes up on iPad so they're easier to tap.
    var controlScale: CGFloat {
        1.0
    }

    public init(video: Video, api: InnerTubeAPI) {
        self.video = video
        _vm = State(initialValue: PlaybackViewModel(api: api))
    }

    public var body: some View {
        bodyWithLifecycleModifiers
            .webSessionRouteToast(vm.webSessionRoute)
    }

    // MARK: - Lifecycle + full player body
    // bodyWithLifecycleModifiers, makeControlsOverlay
    // → PlayerView+Lifecycle.swift

    // MARK: - Control elements
    // PlayerControlsOverlay (playPauseButton, seekButton, progressBar, etc.)
    // → PlayerView+ControlElements.swift

    // MARK: - Picker overlays + share sheet
    // qualityPickerOverlay / speedPickerOverlay / sleepTimerPickerOverlay
    // captionPickerOverlay / audioTrackPickerOverlay / presentShareSheet(url:)
    // → PlayerView+PickerOverlays.swift
}
