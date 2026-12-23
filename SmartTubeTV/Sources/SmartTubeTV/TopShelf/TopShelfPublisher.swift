import SmartTubeCore
import SwiftUI
import TVServices

/// Keeps the Top Shelf in step with Home. A view of its own behind the app's, so nothing else is
/// redrawn when the feed changes.
struct TopShelfPublisher: View {
    private struct Source: Equatable {
        let rows: [TopShelfRow]?
        let layout: HomeLayout
        let deArrow: Bool
    }

    @Environment(TVHomeFeedViewModel.self) private var home
    @Environment(SettingsStore.self) private var store
    @State private var published: TopShelfSnapshot?

    var body: some View {
        let settings = store.settings
        let source = Source(rows: home.topShelfRows, layout: settings.tvHomeLayout, deArrow: settings.deArrowEnabled)
        Color.clear.task(id: source) { await publish(source) }
    }

    private func publish(_ source: Source) async {
        guard let rows = source.rows else { return }
        save(rows, source)
        await loadTitles(of: rows.flatMap { $0.videos.prefix(TopShelfSnapshot.videosPerRow) }, deArrow: source.deArrow)
        guard !Task.isCancelled else { return }
        save(rows, source)
    }

    private func save(_ rows: [TopShelfRow], _ source: Source) {
        let snapshot = TopShelfSnapshot(
            rows, rowTitle: { source.layout.plainTitle(of: $0) },
            videoTitle: { VideoTitle.known(for: $0, deArrow: source.deArrow) })
        guard snapshot != published else { return }
        snapshot.save()
        published = snapshot
        TVTopShelfContentProvider.topShelfContentDidChange()
    }

    /// The titles a card looks up once it is on screen (`VideoTitle`).
    private func loadTitles(of videos: [Video], deArrow: Bool) async {
        await withTaskGroup { group in
            for video in videos {
                group.addTask { _ = await OriginalTitles.shared.load(video.id) }
                if deArrow { group.addTask { _ = await DeArrowService.shared.branding(for: video.id) } }
            }
        }
    }
}
