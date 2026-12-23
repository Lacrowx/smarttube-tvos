import AVFoundation
import SmartTubeCore
import SwiftUI
import UIKit

// MARK: - ShortsPlayerView
//
// Full-screen vertical player for YouTube Shorts.
// Up on the remote advances to the next short; Down goes to the previous one
// (`.onMoveCommand`, `ShortsNavigation`).

public struct ShortsPlayerView: View {
    @State var videos: [Video]
    @State private var vmHolder = PlaybackViewModelHolder()
    var vm: PlaybackViewModel { vmHolder.viewModel(api: api) }
    @State var currentIndex: Int
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) var scenePhase
    @Environment(SettingsStore.self) var store
    @Environment(AuthService.self) var authService
    @Environment(AppServices.self) private var services
    @State var slideOffset: CGFloat = 0
    /// How far a short slides when switching: the screen's height.
    @State var screenHeight: CGFloat = 1080
    @State var isTransitioning = false
    @State var transition: Task<Void, Never>?
    @State var isFetchingMore = false
    /// True while the app is backgrounded — guards onDisappear from calling stop()
    /// when the system fires it as a side-effect of backgrounding.
    @State var isInBackground = false
    let api: InnerTubeAPI

    public init(videos: [Video], startIndex: Int = 0, api: InnerTubeAPI) {
        self.api = api
        self._videos = State(initialValue: videos)
        self._currentIndex = State(initialValue: startIndex)
    }

    /// UI tests (Debug builds, `--uitesting`) run without video and without paging.
    var isUITestRun: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--uitesting")
        #else
        false
        #endif
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                // Until the short's first frame: its thumbnail, blurred.
                stage.ignoresSafeArea()

                if !isUITestRun {
                    // A bare AVPlayerLayer: AVPlayerViewController would hide the SwiftUI overlays from accessibility.
                    PlayerAVLayerView(player: vm.player, videoGravity: .resizeAspectFill)
                        .ignoresSafeArea()
                        .accessibilityHidden(true)
                }

                if vm.isLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.large)
                        if let msg = vm.retryStatusMessage {
                            Text(msg)
                                .font(.caption)
                                .glassCapsule(.small)
                                .transition(.opacity)
                                .animation(.easeInOut(duration: 0.3), value: vm.retryStatusMessage)
                        }
                    }
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.2), value: vm.isLoading)
                }

                if vm.statsForNerdsVisible {
                    StatsForNerdsOverlay(snapshot: vm.statsSnapshot, steps: vm.timelineLines)
                        .transition(.opacity)
                        .animation(.easeInOut(duration: 0.2), value: vm.statsForNerdsVisible)
                }
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                screenHeight = $0
            }
            .offset(y: slideOffset)
            // Shows between two shorts while one slides out and the next slides in.
            .background(.background)
            // `onMoveCommand` needs the focus, and while the controls are hidden nothing else takes it.
            .focusable()
            .onMoveCommand { direction in
                guard !isTransitioning else { return }
                switch direction {
                case .up:
                    if let next = ShortsNavigation.targetIndex(
                        vertical: -100, horizontal: 0, current: currentIndex, count: videos.count)
                    {
                        performVerticalTransition(direction: -1) { goTo(next) }
                    }
                case .down:
                    if let prev = ShortsNavigation.targetIndex(
                        vertical: 100, horizontal: 0, current: currentIndex, count: videos.count)
                    {
                        performVerticalTransition(direction: 1) { goTo(prev) }
                    }
                default:
                    vm.toggleControls()
                }
            }
            .overlay(alignment: .topTrailing) {
                indexBadge
            }
            .overlay {
                if shouldShowControlsOverlay {
                    shortsOverlay
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("shorts.controlsOverlay")
                        .transition(.opacity)
                        .animation(.easeInOut(duration: 0.2), value: shouldShowControlsOverlay)
                }
            }
            .overlay {
                if let err = vm.error {
                    Text(err.localizedDescription)
                        .font(.caption)
                        .glassPanel()
                        .accessibilityIdentifier("shorts.errorBanner")
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isFetchingMore {
                    ProgressView()
                        .padding(16)
                        .glassEffect(.regular, in: .circle)
                        .padding(.bottom, 60)
                        .padding(.trailing, 20)
                        .transition(.opacity)
                }
            }
            .ignoresSafeArea()
            .signInPrompt(for: vm)
            .onAppear {
                services.phonePage.answers?.playerOpened(vm)
                // close() on the way out leaves no item: the short loads again.
                if vm.currentVideoId == videos[currentIndex].id, vm.player.currentItem != nil {
                    if vm.wasPlayingBeforeSuspend { vm.resume() }
                } else {
                    loadVideo(at: currentIndex)
                }
            }
            .onDisappear {
                guard !isInBackground else { return }
                // It would load the next short into the closed player.
                transition?.cancel()
                vm.close()
            }
            .onChange(of: vm.videoEnded) { _, ended in
                if ended { advanceAfterEnd() }
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background:
                    isInBackground = true
                    vm.handleBackground()
                case .active:
                    isInBackground = false
                    vm.handleForeground()
                default:
                    break
                }
            }
        }
    }

    private var stage: some View {
        let video = videos[currentIndex]
        let primary = video.hasPortraitThumbnail ? video.portraitThumbnailURL : video.thumbnailURL
        return ThumbnailImage(
            urls: ([primary].compactMap { $0 } + video.thumbnailFallbackURLs).uniqued(), maxPointSize: 640
        ) { _ in
            ArtworkPlaceholder()
        }
        .blur(radius: 40)
        .id(video.id)
    }

    private var shouldShowControlsOverlay: Bool {
        vm.controlsVisible
    }
}
