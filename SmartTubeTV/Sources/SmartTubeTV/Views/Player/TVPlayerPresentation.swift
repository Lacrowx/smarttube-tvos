import SmartTubeCore
import SwiftUI

extension View {
    /// Plays `item` full screen, above the sidebar. Pushed onto a tab's navigation stack, the
    /// player belonged to that tab: the sidebar could show over it, and switching tabs hid it
    /// while it kept its place (and resumed) in the old tab.
    /// A full-screen cover is see-through on tvOS 26, so it gets the theme's background.
    func tvPlayerCover(item: Binding<Video?>, api: InnerTubeAPI) -> some View {
        fullScreenCover(item: item) { video in
            PlayerView(video: video, api: api)
                .presentationBackground(.background)
        }
    }
}
