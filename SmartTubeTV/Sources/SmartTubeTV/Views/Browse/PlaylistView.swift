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
        .onChange(of: store.settings.hideShorts, initial: true) { _, hide in vm.hideShorts = hide }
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
            if store.settings.compactThumbnails {

                LazyVStack(spacing: 0) {
                    ForEach(displayVideos, id: \.playlistEntryID) { video in
                        VideoCardView(
                            video: video, compact: true, currentPlaylistId: playlistId,
                            onSelect: {
                                Task { @MainActor in
                                    let captured = displayVideos
                                    await CurrentQueueStore.shared.replaceAll(with: captured)
                                    let startIdx =
                                        captured.firstIndex { $0.playlistEntryID == video.playlistEntryID } ?? 0
                                    selectedVideo = await CurrentQueueStore.shared.videoAt(index: startIdx) ?? video
                                }
                            }
                        )
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                        .accessibilityIdentifier("video.card.\(video.id)")
                        .onAppear { vm.loadMoreIfNeeded(lastVideo: video) }
                        Divider().padding(.horizontal)
                    }
                    if vm.isLoading {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    }
                }
            } else {
                let columnCount = 4
                LazyVStack(alignment: .leading, spacing: videoGridRowSpacing) {
                    ForEach(Array(stride(from: 0, to: displayVideos.count, by: columnCount)), id: \.self) { startIdx in
                        let rowVideos = Array(
                            displayVideos[startIdx..<min(startIdx + columnCount, displayVideos.count)])
                        HStack(alignment: .top, spacing: videoGridRowSpacing) {
                            ForEach(rowVideos, id: \.playlistEntryID) { video in
                                VideoCardView(
                                    video: video, compact: false, currentPlaylistId: playlistId,
                                    onSelect: {
                                        Task { @MainActor in
                                            let captured = displayVideos
                                            await CurrentQueueStore.shared.replaceAll(with: captured)
                                            let startIdx =
                                                captured.firstIndex { $0.playlistEntryID == video.playlistEntryID } ?? 0
                                            selectedVideo =
                                                await CurrentQueueStore.shared.videoAt(index: startIdx) ?? video
                                        }
                                    }
                                )
                                .frame(maxWidth: .infinity)
                                .accessibilityIdentifier("video.card.\(video.id)")
                            }
                            let remainder = columnCount - rowVideos.count
                            if remainder > 0 {
                                ForEach(0..<remainder, id: \.self) { _ in
                                    Color.clear.frame(maxWidth: .infinity)
                                }
                            }
                        }
                        .onAppear {
                            if let last = rowVideos.last { vm.loadMoreIfNeeded(lastVideo: last) }
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                if vm.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
        }
        .accessibilityIdentifier("playlistView.feed")
    }

    private var displayVideos: [Video] { vm.displayedVideos }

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

private extension Video {
    /// A playlist can hold a video twice: its position tells the two entries apart.
    var playlistEntryID: String { "\(playlistIndex ?? -1)-\(id)" }
}
