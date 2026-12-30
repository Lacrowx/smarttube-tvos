import SmartTubeCore
import SwiftUI

// MARK: - Content overlay

/// What the content overlay needs from AVKit that the view model doesn't track.
@MainActor @Observable
final class TVNativeOverlayModel {
    /// The player has had an item: the loading placeholder (thumbnail + title) is done.
    var hadItem = false
    /// The current item has subtitle renditions, shown by Apple's Subtitles menu instead of
    /// the app's own captions.
    var itemHasSubtitles = false
    /// Apple's controls are on screen.
    var transportBarVisible = false
    /// AVKit's full-width focus container has focus, not one of its buttons.
    var videoOrScrubberFocused = false
    /// Something shows over the player (AVKit's info panel, a menu, the comments panel).
    var panelOverPlayer = false
    /// The transport bar's focused icon button, named above it.
    var focusedControl: TVNativeFocusedControl?

    /// A segment's button shows only while Select presses it. Under Apple's controls that is on the
    /// scrubber, for going back only, and not while paused: Select then ends the scrubbing.
    func showsSegmentButton(for vm: PlaybackViewModel) -> Bool {
        guard let button = vm.segmentButton, !panelOverPlayer else { return false }
        guard transportBarVisible else { return true }
        return button == .goBack && videoOrScrubberFocused && (vm.isPlaying || vm.playbackHasEnded)
    }

    /// The result of a Watch Later or playlist action, shown as a toast.
    var notice: String?
}

/// A transport bar button and where it is, in the content overlay's coordinates.
struct TVNativeFocusedControl: Equatable {
    let label: String
    let frame: CGRect
}

/// The custom info panel tabs' height (Related, Description).
enum TVNativeInfoPanel {
    static let height: CGFloat = 400
}

/// A custom info panel tab's content on the glass panel the tabs share, so what it shows stays
/// legible over any video.
struct TVInfoPanel<Content: View>: View {
    /// Clips the content to the panel, for content that scrolls under the panel's edges.
    var clipsContent = false
    @ViewBuilder let content: Content

    private let shape = RoundedRectangle(cornerRadius: TVCornerRadius.panel, style: .continuous)

    var body: some View {
        Group {
            if clipsContent {
                content.clipShape(shape)
            } else {
                content
            }
        }
        .glassEffect(.regular, in: shape)
        .frame(height: TVNativeInfoPanel.height)
    }
}

/// Drawn in AVPlayerViewController's contentOverlayView: under the transport bar, over the video.
/// Lays out in the overlay's safe area, which AVKit shrinks to keep clear of its own controls.
struct TVNativeContentOverlay: View {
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
                Text(message(for: error))
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .glassPanel()
                    .frame(maxWidth: 1100)
            }
            if let cue = vm.currentCaptionCue, !model.itemHasSubtitles {
                CaptionCueView(text: cue.text)
                    .padding(.bottom, 40)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            // A "show Skip button" segment, or one that was just skipped. Not focusable and not one
            // of AVKit's contextual actions: those take focus, and with it every press but Select.
            // Select is `selectShortcut`.
            if let button = vm.segmentButton, model.showsSegmentButton(for: vm) {
                Text(button == .skip ? "Skip" : "Undo Skip")
                    .font(.callout.weight(.semibold))
                    .focusedCapsule()
                    .accessibilityIdentifier(AccessibilityID.playerSegmentButton)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            if showsEndScreen {
                TVEndScreenBubble(vm: vm)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .transition(
                        .asymmetric(
                            insertion: .scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity),
                            removal: .opacity))
            }
            // Once the video has ended, the end screen's bubble holds the countdown.
            if let upNext = vm.upNext, !showsEndScreen {
                upNextCard(upNext)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(duration: 0.5, bounce: 0.25), value: showsEndScreen)
    }

    private var thumbnails: ThumbnailOptions { ThumbnailOptions(vm.settings) }

    // MARK: End screen

    /// Hidden while Apple's controls or panels are up, except once the video has ended: AVKit
    /// then shows its controls, and the bubble holds the Up Next countdown.
    private var showsEndScreen: Bool {
        vm.showsEndScreenBubble && !model.panelOverPlayer && (!model.transportBarVisible || vm.playbackHasEnded)
    }

    // MARK: Up Next

    /// Select plays the video at once (`selectShortcut`).
    private func upNextCard(_ upNext: UpNextCountdown) -> some View {
        HStack(spacing: 24) {
            ThumbnailImage(
                urls: ([upNext.video.thumbnailURL].compactMap { $0 } + upNext.video.thumbnailFallbackURLs).uniqued(),
                maxPointSize: 256, deArrowVideoId: thumbnails.deArrowVideoId(for: upNext.video)
            ) { _ in
                ArtworkPlaceholder()
            }
            .frame(width: 256, height: 144)
            .clipShape(.rect(cornerRadius: TVCornerRadius.thumbnail))
            VStack(alignment: .leading, spacing: 6) {
                Text("Up Next in \(upNext.secondsLeft)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                VideoTitle(video: upNext.video, deArrow: thumbnails.deArrow)
                    .font(.callout.weight(.semibold))
                    .lineLimit(2)
                Text("Press Select to play now")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 732, alignment: .leading)
        .glassPanel()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    /// A network block says what to do next (sign in, or sign in again).
    private func message(for error: any Error) -> String {
        if let apiError = error as? APIError, case .ipBlocked = apiError {
            return PlaybackBlockGuidance.message(signedIn: vm.hasAuthToken)
        }
        return error.localizedDescription
    }

    private var loadingPlaceholder: some View {
        ZStack {
            // The feed's thumbnail is already cached and shows at once; the 1280×720 one
            // replaces it when it arrives.
            Color.clear
                .overlay {
                    ZStack {
                        AsyncImage(url: video.thumbnailURL) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Color.clear
                        }
                        TVHighResThumbnail(
                            urls: [video.maxResThumbnailURL].compactMap { $0 } + video.highResThumbnailFallbackURLs)
                        ThumbnailImage(
                            urls: [], maxPointSize: 1920, deArrowVideoId: thumbnails.deArrowVideoId(for: video)
                        ) { _ in
                            Color.clear
                        }
                    }
                }
                .clipped()
            let title = vm.displayTitle.isEmpty ? video.title : vm.displayTitle
            if !title.isEmpty {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .glassPanel()
                    .frame(maxWidth: 1200)
                    .padding(.top, 340)  // below AVKit's centred spinner
            }
        }
        // The whole screen, like the spinner: AVKit shrinks the safe area while its controls
        // show, which moved the picture up and cut most of it off.
        .ignoresSafeArea()
    }
}

/// What comes and goes with Apple's controls: the title, the focused button's name, and the
/// toasts; and Stats for Nerds. Its hosting controller ignores the overlay's safe area:
/// AVKit shrinks that to a 230-point strip while one of its menus is open, which pushed the title
/// and the stats off the top of the screen.
struct TVNativeControlsOverlay: View {
    let vm: PlaybackViewModel
    let model: TVNativeOverlayModel
    let video: Video

    /// tvOS's title-safe area, which the safe area itself can't be relied on for here.
    static let titleSafeInsets = EdgeInsets(top: 60, leading: 80, bottom: 60, trailing: 80)
    /// Less room above and below the title than beside it, so the glass stays a slim bar.
    private static let titleGlassInsets = EdgeInsets(top: 16, leading: 28, bottom: 16, trailing: 28)

    var body: some View {
        @Bindable var model = model
        ZStack {
            titleBlock
                .opacity(showsControls ? 1 : 0)
                .animation(.easeInOut(duration: 0.35), value: showsControls)
            if vm.statsForNerdsVisible {
                StatsForNerdsOverlay(snapshot: vm.statsSnapshot, steps: vm.timelineLines)
            }
            if model.transportBarVisible, let control = model.focusedControl {
                focusedControlLabel(control)
            }
            Color.clear
                .padding(Self.titleSafeInsets)
                .toast(message: $model.notice, duration: .seconds(4))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    /// What the title leaves to the top right corner.
    private var titleTrailingRoom: CGFloat {
        vm.statsForNerdsVisible ? StatsForNerdsOverlay.panelWidth + 40 : 0
    }

    /// With Apple's controls (the transport bar and its tabs): they fade out as the video plays
    /// on, and the title and shade go with them.
    private var showsControls: Bool { model.transportBarVisible && model.hadItem && vm.error == nil }

    /// The video playing now: this view is built once, with the video the player opened with,
    /// and autoplay or the queue moves on from it.
    private var current: Video { vm.currentVideo ?? video }

    private var title: String {
        vm.displayTitle.isEmpty ? current.title : vm.displayTitle
    }

    /// "Channel · 3 days ago"; a live or upcoming stream has no age.
    private var channelAndAge: String {
        let channel = vm.playerInfo?.video.channelTitle ?? current.channelTitle
        let isLive = vm.playerInfo?.video.isLive ?? current.isLive
        let published = isLive || current.isUpcoming ? nil : (current.publishedAt ?? vm.publishedAt)
        return [channel, published.flatMap { VideoAge.label(publishedAt: $0) }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Top left, on glass, which keeps it legible over any video. While something shows in the top
    /// right, a longer title wraps sooner.
    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title2.weight(.bold))
                .lineLimit(2)
            if !channelAndAge.isEmpty {
                Text(channelAndAge)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .glassPanel(insets: Self.titleGlassInsets)
        .padding(.trailing, titleTrailingRoom)
        .padding(Self.titleSafeInsets)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityHidden(!showsControls)
    }

    private func focusedControlLabel(_ control: TVNativeFocusedControl) -> some View {
        Text(control.label)
            .font(.caption.weight(.semibold))
            .glassCapsule(.small)
            .fixedSize()
            .position(x: control.frame.midX, y: control.frame.minY - 36)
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
