import SmartTubeCore
import SwiftUI

// MARK: - PlaylistView
//
// Shows the videos inside a user playlist.
// Mirrors the Android `PlaylistFragment`.

public struct PlaylistView: View {
    public let playlistId: String
    public let playlistTitle: String

    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.dismiss) private var dismiss
    @State private var model = LazyModel<PlaylistViewModel>()
    private var vm: PlaylistViewModel { model { PlaylistViewModel(api: api) } }
    @State private var selectedVideo: Video?
    @State private var channelDestination: ChannelDestination?
    @State private var confirmsClearQueue = false

    public init(playlistId: String, playlistTitle: String) {
        self.playlistId = playlistId
        self.playlistTitle = playlistTitle
    }

    public var body: some View {
        Group {
            if vm.isLoading && vm.videos.isEmpty {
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
        .tvPlayerCover(item: $selectedVideo, api: api)
        .navigationDestination(item: $channelDestination) { dest in
            ChannelView(channelId: dest.channelId, api: api)
        }
        .opensChannels($channelDestination)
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
            await CurrentQueueStore.shared.clear()
            dismiss()
        }
    }

    /// The playlist's title, and the queue's Clear button, scrolling with the videos.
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
            VideoGrid(
                videos: displayVideos, kind: .video(playlistId: playlistId), onSelect: play,
                onNearEnd: { if let last = displayVideos.last { vm.loadMoreIfNeeded(lastVideo: last) } }
            )
            // Compact cards bring their own padding.
            .padding(.horizontal, store.settings.compactThumbnails ? 0 : nil)
            if vm.isLoading {
                ProgressView().frame(maxWidth: .infinity).padding()
            }
        }
        .accessibilityIdentifier("playlistView.feed")
    }

    private var displayVideos: [Video] { vm.displayedVideos }

    /// Plays from `video` on, the page's videos becoming the queue.
    private func play(_ video: Video) {
        Task { @MainActor in
            let captured = displayVideos
            await CurrentQueueStore.shared.replaceAll(with: captured)
            let startIdx = captured.firstIndex { $0.gridID == video.gridID } ?? 0
            selectedVideo = await CurrentQueueStore.shared.videoAt(index: startIdx) ?? video
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: AppSymbol.stackLayers)
                .font(.system(size: 60))
                .foregroundStyle(.secondary)
            Text("No videos in this playlist")
                .font(.headline)
                .foregroundStyle(.secondary)
            Button("Refresh") { vm.load(playlistId: playlistId, refresh: true) }
                .primaryActionButtonStyle()
                .accessibilityIdentifier("playlistView.refreshButton")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
