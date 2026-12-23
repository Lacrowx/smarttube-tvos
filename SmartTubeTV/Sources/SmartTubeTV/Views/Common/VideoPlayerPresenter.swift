import SmartTubeCore
import SwiftUI

// MARK: - VideoPlayerPresenter
//
// The one place the app opens the player: screens call `play` on the presenter in their
// environment instead of each presenting a player of its own. Home reads `video` to pause its
// featured videos while a player is open.

@MainActor
@Observable
final class VideoPlayerPresenter {
    /// The video the open player started with; nil when no player is open.
    var video: Video?

    func play(_ video: Video) {
        self.video = video
    }

    /// Plays a video picked outside the app. A sheet or Shorts left open would keep the player from
    /// opening.
    func playFromOutside(_ video: Video) {
        if self.video == nil {
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                scene.keyWindow?.rootViewController?.dismiss(animated: false)
            }
        }
        play(video)
    }

    /// Plays `queue[index]` with `queue` as the Queue (Next plays on through it).
    func play(_ video: Video, queue: [Video], at index: Int) {
        Task {
            let position = await CurrentQueueStore.shared.replaceAll(with: queue, around: index)
            self.video = await CurrentQueueStore.shared.videoAt(index: position) ?? video
        }
    }

    /// Plays a video of the Queue, which stays as it is.
    func playFromQueue(_ video: Video) {
        Task { self.video = await CurrentQueueStore.shared.entry(for: video) }
    }
}

extension EnvironmentValues {
    @Entry var videoPlayer: VideoPlayerPresenter?
}

extension View {
    /// Opens the player for everything below, unless a presenter above already does. Inside
    /// the player there is none (a channel page opened from the player plays over it), as the
    /// player's content doesn't see the presenter that shows it.
    func presentsVideoPlayer(_ presenter: VideoPlayerPresenter? = nil) -> some View {
        modifier(VideoPlayerPresenting(given: presenter))
    }
}

private struct VideoPlayerPresenting: ViewModifier {
    let given: VideoPlayerPresenter?
    @Environment(\.videoPlayer) private var outer
    @Environment(\.innerTubeAPI) private var api
    @State private var own = VideoPlayerPresenter()

    func body(content: Content) -> some View {
        if outer != nil {
            content
        } else {
            let presenter = given ?? own
            content
                .environment(\.videoPlayer, presenter)
                .tvPlayerCover(item: Binding(get: { presenter.video }, set: { presenter.video = $0 }), api: api)
        }
    }
}
