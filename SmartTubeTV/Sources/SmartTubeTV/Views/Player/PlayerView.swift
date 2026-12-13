import AVFoundation
import AVKit
import SmartTubeCore
import SwiftUI
import UIKit
import os

// MARK: - PlayerView
//
// Full-screen video player: Apple's tvOS player (`nativePlayer`, TVNativePlayerView.swift)
// with the title overlay and the blocked-network toast on top.
// Mirrors the Android `PlaybackFragment`.

public struct PlayerView: View {
    public let video: Video
    let api: InnerTubeAPI
    @State private var vmHolder = PlaybackViewModelHolder()
    var vm: PlaybackViewModel { vmHolder.viewModel(api: api) }
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.dismiss) var dismiss
    @Environment(SettingsStore.self) var store
    @Environment(AuthService.self) var authService
    @State var channelDestination: ChannelDestination?
    /// True while the app is backgrounded. Prevents `onDisappear` from calling
    /// `suspend()` when the system fires it as a side-effect of backgrounding rather
    /// than actual navigation away from the player.
    @State var isInBackground = false
    /// True while this PlayerView instance is the top-most visible view.
    /// Guards scenePhase handlers so only the visible instance calls handleForeground/handleBackground,
    /// preventing ghost VMs from resuming audio when a new PlayerView is pushed on top.
    @State var isVisible = false

    public init(video: Video, api: InnerTubeAPI) {
        self.video = video
        self.api = api
    }

    public var body: some View {
        bodyWithLifecycleModifiers
            .blockedNetworkRouteToast(vm.blockedNetworkRoute)
    }

    // MARK: - Lifecycle + full player body
    // bodyWithLifecycleModifiers → PlayerView+Lifecycle.swift
    // Apple's player, its menus and tabs → TVNativePlayerView.swift
}
