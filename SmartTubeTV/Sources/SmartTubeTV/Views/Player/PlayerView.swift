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
    /// Gets the ID of the video on screen; nil while a page covers it.
    private let onVideoChange: (String?) -> Void
    @State private var vmHolder = PlaybackViewModelHolder()
    var vm: PlaybackViewModel { vmHolder.viewModel(api: api) }
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.dismiss) var dismiss
    @Environment(SettingsStore.self) var store
    @Environment(AuthService.self) var authService
    @Environment(AppServices.self) var services
    @State var pageOverPlayer: PlayerPage?
    /// True while this PlayerView instance is the top-most visible view.
    /// Guards scenePhase handlers so only the visible instance calls handleForeground/handleBackground,
    /// preventing ghost VMs from resuming audio when a new PlayerView is pushed on top.
    @State var isVisible = false

    public init(video: Video, api: InnerTubeAPI, onVideoChange: @escaping (String?) -> Void = { _ in }) {
        self.video = video
        self.api = api
        self.onVideoChange = onVideoChange
    }

    public var body: some View {
        bodyWithLifecycleModifiers
            .blockedNetworkRouteToast(vm.blockedNetworkRoute)
            .signInPrompt(for: vm)
            .onChange(of: pageOverPlayer == nil ? vm.currentVideo?.id : nil, initial: true) { onVideoChange($1) }
    }
}
