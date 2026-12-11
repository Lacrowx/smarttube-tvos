import SmartTubeIOSCore
import SwiftUI

/// A video's title as it was uploaded, not YouTube's translation (see `OriginalTitles`).
struct VideoTitle: View {
    let video: Video
    /// Shown instead, when the DeArrow setting is on.
    var deArrowTitle: String?
    @State private var loaded: (videoId: String, title: String)?

    var body: some View {
        Text(title)
            .task(id: video.id) {
                if let title = await OriginalTitles.shared.load(video.id) { loaded = (video.id, title) }
            }
    }

    private var title: String {
        if let deArrowTitle { return deArrowTitle }
        if let loaded, loaded.videoId == video.id { return loaded.title }
        return OriginalTitles.shared.cached(video.id) ?? video.title
    }
}
