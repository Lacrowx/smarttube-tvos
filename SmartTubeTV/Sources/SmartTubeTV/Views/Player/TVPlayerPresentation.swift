import SmartTubeCore
import SwiftUI
import UIKit

extension View {
    /// Shows `presenter`'s player full screen, above the sidebar. Pushed onto a tab's navigation stack, the
    /// player belonged to that tab: the sidebar could show over it, and switching tabs hid it
    /// while it kept its place (and resumed) in the old tab.
    /// A full-screen cover is see-through on tvOS 26, so it gets the theme's background.
    func tvPlayerCover(_ presenter: VideoPlayerPresenter, api: InnerTubeAPI) -> some View {
        fullScreenCover(isPresented: Binding(get: { presenter.isOpen }, set: { presenter.isOpen = $0 })) {
            if let opening = presenter.opening {
                PlayerView(video: opening.video, api: api, onVideoChange: { presenter.videoOnScreen = $0 })
                    // Without it, another opening keeps the state of the open player, and so the video it plays.
                    .id(opening.id)
                    .presentationBackground(.background)
            }
        }
    }
}

extension UIApplication {
    /// For a player's `onDisappear`, which leaving the app can fire too. `scenePhase` still says background when
    /// a video picked in the Top Shelf closes the player.
    var isInBackground: Bool { applicationState == .background }
}
