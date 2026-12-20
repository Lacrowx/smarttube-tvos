import SmartTubeCore
import SwiftUI

// MARK: - PlaylistView
//
// Mirrors the Android `PlaylistFragment`.

public struct PlaylistView: View {
    public let playlistId: String
    public let playlistTitle: String

    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.queueStore) private var queueStore
    @Environment(\.videoPlayer) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var model = LazyModel<PlaylistViewModel>()
    private var vm: PlaylistViewModel { model { PlaylistViewModel(api: api) } }
    @State private var confirmsClearQueue = false

    public init(playlistId: String, playlistTitle: String) {
        self.playlistId = playlistId
        self.playlistTitle = playlistTitle
    }

    public var body: some View {
        Group {
            if vm.isAwaitingContent && vm.videos.isEmpty {
                ProgressView("Loading…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.videos.isEmpty {
                emptyState
            } else {
                content
            }
        }
        .navigationTitle(playlistTitle)
        // tvOS pins a navigation title and toolbar buttons over the scrolling cards, so the list
        // has its own header (`header`). The bar stays for the loading and empty states.
        .toolbar(vm.videos.isEmpty ? .visible : .hidden, for: .navigationBar)
        .onAppear {
            vm.load(playlistId: playlistId)
        }
        .onChange(of: FeedFilter(store.settings, for: .playlist), initial: true) { _, feedFilter in
            vm.filter = feedFilter
        }
        .onDisappear { vm.cancelLoading() }
        .alert("Error", isPresented: hasError, presenting: vm.error) { _ in
            Button("Retry") { vm.retry(playlistId: playlistId) }
            Button("Dismiss", role: .cancel) { vm.error = nil }
        } message: { err in
            Text(err.localizedDescription)
        }
    }

    /// Closing the alert in any way clears the error, so it doesn't come back.
    private var hasError: Binding<Bool> {
        Binding(get: { vm.error != nil }, set: { if !$0 { vm.error = nil } })
    }

    private func clearQueue() {
        Task {
            await queueStore.clear()
            dismiss()
        }
    }

    /// The playlist's title, Add to Home and Add to Sidebar, or the queue's Clear button, scrolling with the
    /// videos.
    private var header: some View {
        HStack(spacing: 40) {
            Text(playlistTitle)
                .font(.title2.weight(.bold))
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if playlistId == CurrentQueueStore.playlistID {
                // Its natural width: squeezed, the label was cut to "Clea…ueue". It asks first:
                // it is the top-most button on the page, one Up and Select away.
                Button(role: .destructive) {
                    confirmsClearQueue = true
                } label: {
                    Label("Clear Queue", systemImage: AppSymbol.trash)
                }
                .fixedSize()
                .alert("Clear the queue?", isPresented: $confirmsClearQueue) {
                    Button("Clear Queue", role: .destructive) { clearQueue() }
                    Button("Cancel", role: .cancel) {}
                }
            } else {
                AddToLayoutButton(source: HomeRowSource.playlist(id: playlistId, title: playlistTitle))
                    .fixedSize()
                AddToLayoutButton(source: SidebarEntry.playlist(id: playlistId, title: playlistTitle))
                    .fixedSize()
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        // Up from any card reaches the button, not only from the card below it.
        .focusSection()
    }

    private var content: some View {
        ScrollView {
            header
            if displayVideos.isEmpty, !vm.isLoading {
                // Settings hide every video.
                emptyState
            } else {
                VideoGrid(
                    videos: displayVideos, kind: .video(playlistId: playlistId), onSelect: play,
                    onNearEnd: { vm.loadMore() }
                )
                .padding(.horizontal)
            }
            if vm.isLoading { NextPageSpinner() }
        }
        .accessibilityIdentifier("playlistView.feed")
    }

    private var displayVideos: [Video] { vm.displayedVideos }

    /// Plays from `video` on, the page's videos becoming the queue. The queue's own page plays
    /// on in it as it is: it may hold videos the page hides.
    private func play(_ video: Video) {
        if playlistId == CurrentQueueStore.playlistID {
            player?.playFromQueue(video)
            return
        }
        let videos = displayVideos
        player?.play(video, queue: videos, at: videos.firstIndex { $0.gridID == video.gridID } ?? 0)
    }

    private var emptyState: some View {
        EmptyStateView(symbol: AppSymbol.stackLayers, title: "No videos in this playlist") {
            Button("Refresh") { vm.load(playlistId: playlistId, refresh: true) }
                .primaryActionButtonStyle()
                .accessibilityIdentifier("playlistView.refreshButton")
        }
    }
}
