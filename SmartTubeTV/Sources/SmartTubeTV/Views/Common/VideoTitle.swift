import SmartTubeCore
import SwiftUI

/// A video's title as it was uploaded, not YouTube's translation (see `OriginalTitles`).
struct VideoTitle: View {
    let video: Video
    /// Settings › DeArrow: the community's title instead, when there is one.
    var deArrow = false
    @State private var loaded: (videoId: String, title: String)?
    @State private var community: (videoId: String, title: String)?

    var body: some View {
        Text(title)
            .task(id: video.id) {
                if let title = await OriginalTitles.shared.load(video.id) { loaded = (video.id, title) }
            }
            .task(id: deArrow ? video.id : nil) {
                guard deArrow, video.playlistId != video.id,
                    let title = await DeArrowService.shared.branding(for: video.id)?.title
                else { return }
                community = (video.id, title)
            }
    }

    private var title: String {
        if deArrow, let community, community.videoId == video.id { return community.title }
        if deArrow, let title = DeArrowService.shared.cached(video.id)?.title { return title }
        if let loaded, loaded.videoId == video.id { return loaded.title }
        return Self.known(for: video, deArrow: deArrow)
    }

    /// The title to show as far as it is known by now, for text that isn't a view of its own.
    static func known(for video: Video, deArrow: Bool) -> String {
        if deArrow, let title = DeArrowService.shared.cached(video.id)?.title { return title }
        return OriginalTitles.shared.cached(video.id) ?? video.title
    }
}
