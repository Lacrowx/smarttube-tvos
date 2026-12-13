import SmartTubeCore
import SwiftUI

extension View {
    /// Plays `item` full screen, above the tab bar. Pushed onto a tab's navigation stack, the
    /// player belonged to that tab: the tab bar could show over it, and switching tabs hid it
    /// while it kept its place (and resumed) in the old tab. Its own NavigationStack (a
    /// separate presentation, not a nested one) lets the player open the channel page.
    /// A full-screen cover is see-through on tvOS 26, so it gets the theme's background:
    /// without it the tab behind showed through the channel page.
    func tvPlayerCover(item: Binding<Video?>, api: InnerTubeAPI) -> some View {
        fullScreenCover(item: item) { video in
            NavigationStack { PlayerView(video: video, api: api) }
                .presentationBackground(.background)
        }
    }
}
