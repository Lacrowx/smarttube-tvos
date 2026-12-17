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
    /// Apple's controls are on screen: Select belongs to them, so the Skip button hides.
    var transportBarVisible = false
    /// Something shows over the player (AVKit's info panel, a menu, the comments panel).
    var panelOverPlayer = false
    /// The transport bar's focused icon button, named above it.
    var focusedControl: TVNativeFocusedControl?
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
            // those take focus, and with it every press but Select. Select is `selectShortcut`.
            if vm.currentToastSegment != nil, !model.transportBarVisible {
                Text("Skip")
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 56)
                    .padding(.vertical, 16)
                    .glassEffect(.regular, in: Capsule())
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
            if vm.statsForNerdsVisible {
                StatsForNerdsOverlay(snapshot: vm.statsSnapshot)
            }
            // Once the video has ended, the end screen's bubble holds the countdown.
            if let upNext = vm.upNext, !showsEndScreen {
                upNextCard(upNext)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(duration: 0.5, bounce: 0.25), value: showsEndScreen)
    }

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
            ZStack {
                Color.black.opacity(0.4)
                TVHighResThumbnail(
                    urls: [upNext.video.thumbnailURL].compactMap { $0 } + upNext.video.thumbnailFallbackURLs)
            }
            .frame(width: 256, height: 144)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 6) {
                Text("Up Next in \(upNext.secondsLeft)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(upNext.video.title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(2)
                Text("Press Select to play now")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 780, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28))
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
            Color.black
                .overlay {
                    ZStack {
                        AsyncImage(url: video.thumbnailURL) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Color.black
                        }
                        TVHighResThumbnail(
                            urls: [video.maxResThumbnailURL].compactMap { $0 } + video.highResThumbnailFallbackURLs)
                    }
                }
                .clipped()
                .overlay(Color.black.opacity(0.55))
            let title = vm.displayTitle.isEmpty ? video.title : vm.displayTitle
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
        // The whole screen, like the spinner: AVKit shrinks the safe area while its controls
        // show, which moved the picture up and cut most of it off.
        .ignoresSafeArea()
    }
}

/// What comes and goes with Apple's controls: the title, the shade under the transport bar, the
/// focused button's name, and the toasts. Its hosting controller ignores the overlay's safe area:
/// AVKit shrinks that to a 230-point strip while one of its menus is open, which pushed the title
/// off the top of the screen.
struct TVNativeControlsOverlay: View {
    let vm: PlaybackViewModel
    let model: TVNativeOverlayModel
    let video: Video

    /// tvOS's title-safe area, which the safe area itself can't be relied on for here.
    private static let titleSafeInsets = EdgeInsets(top: 60, leading: 80, bottom: 60, trailing: 80)

    var body: some View {
        @Bindable var model = model
        ZStack {
            Group {
                controlsShade
                titleBlock
            }
            .opacity(showsControls ? 1 : 0)
            .animation(.easeInOut(duration: 0.35), value: showsControls)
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

    /// Top left, over a shade that keeps white text readable on a bright video.
    private var titleBlock: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 320)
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
            // The full title-safe width; only a title longer than that wraps.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Self.titleSafeInsets)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityHidden(!showsControls)
    }

    /// Under the transport bar and the Related shelf, so they stay readable on a bright video.
    private var controlsShade: some View {
        LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
            .frame(height: 560)
            .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private func focusedControlLabel(_ control: TVNativeFocusedControl) -> some View {
        Text(control.label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.black.opacity(0.6), in: Capsule())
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
