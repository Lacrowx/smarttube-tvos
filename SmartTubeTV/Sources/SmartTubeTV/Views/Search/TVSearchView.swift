import SmartTubeCore
import SwiftUI

// MARK: - TVSearchView
//
// tvOS search on the system `.searchable` screen: the keyboard sits at the top and the results
// update below while typing; history and YouTube's suggestions appear as search suggestions.
// Only a submitted search is saved to the history.

struct TVSearchView: View {
    @Environment(SearchViewModel.self) private var vm
    @Environment(SettingsStore.self) private var store
    @Environment(\.videoPlayer) private var player
    @Environment(\.navigate) private var navigate

    private static let keystrokeDebounce: Duration = .milliseconds(600)
    private static let historySuggestionCount = 5
    private static let channelColumns = 6

    var body: some View {
        @Bindable var vm = vm
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !vm.query.isEmpty {
                    SearchFilterBar(filter: vm.filter, onChange: vm.applyFilter)
                }
                content
            }
            .padding(.horizontal, TVHomeRowView.horizontalInset)
        }
        .searchable(text: $vm.query, prompt: "Search YouTube")
        .searchSuggestions {
            ForEach(suggestions, id: \.self) { suggestion in
                Text(suggestion).searchCompletion(suggestion)
            }
        }
        .onSubmit(of: .search) { vm.search() }
        .onChange(of: FeedFilter(store.settings, for: .search), initial: true) { _, feedFilter in
            vm.feedFilter = feedFilter
        }
        .task(id: vm.query) {
            await vm.updateSuggestions(for: vm.query)
            guard !vm.query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            try? await Task.sleep(for: Self.keystrokeDebounce)
            guard !Task.isCancelled else { return }
            vm.search(recordHistory: false)
        }
    }

    // MARK: - Suggestions

    private var suggestions: [String] {
        guard vm.query.isEmpty else { return vm.suggestions }
        let recent = vm.history.prefix(Self.historySuggestionCount).map(\.query)
        return recent + vm.suggestions.filter { !recent.contains($0) }
    }

    // MARK: - Results

    @ViewBuilder private var content: some View {
        let results = vm.displayedResults
        let hasResults = !results.isEmpty || !vm.channels.isEmpty || !vm.playlists.isEmpty
        if vm.isLoading && !hasResults {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
        } else if hasResults {
            // The last kind of result shown loads the next page.
            if !vm.channels.isEmpty {
                channelResults(loadsMore: results.isEmpty && vm.playlists.isEmpty)
            }
            if !vm.playlists.isEmpty {
                playlistResults(loadsMore: results.isEmpty)
            }
            if !results.isEmpty {
                VideoGrid(videos: results, onSelect: { play($0, from: results) }, onNearEnd: vm.loadMore)
                    .accessibilityIdentifier(AccessibilityID.searchResults)
            }
            if vm.isLoading {
                ProgressView().frame(maxWidth: .infinity).padding()
            }
        } else if !vm.query.isEmpty, vm.error != nil {
            ContentUnavailableView {
                Label("Couldn't Search", systemImage: AppSymbol.warning)
            } description: {
                Text("Check your connection and try again.")
            } actions: {
                Button("Try Again") { vm.search() }
                    .primaryActionButtonStyle()
            }
            .padding(.top, 60)
        } else if !vm.query.isEmpty, !vm.isLoading {
            ContentUnavailableView {
                Label("No Results for “\(vm.query)”", systemImage: AppSymbol.search)
            } description: {
                Text("Check the spelling or try another search.")
            } actions: {
                Button("Try Again") { vm.search() }
                    .primaryActionButtonStyle()
            }
            .padding(.top, 60)
        }
    }

    private func channelResults(loadsMore: Bool) -> some View {
        TVCardGrid(
            items: vm.channels, columns: Self.channelColumns, onNearEnd: loadsMore ? { vm.loadMore() } : nil
        ) { channel, width in
            TVChannelCard(channel: channel, width: width) { navigate?(.channel(id: channel.id)) }
        }
    }

    private func playlistResults(loadsMore: Bool) -> some View {
        TVCardGrid(
            items: vm.playlists, columns: VideoCardKind.video().columns, onNearEnd: loadsMore ? { vm.loadMore() } : nil
        ) { playlist, width in
            TVPlaylistCard(playlist: playlist, width: width) {
                navigate?(.playlist(id: playlist.id, title: playlist.title))
            }
        }
    }

    /// Plays from `video` on, the results becoming the queue.
    private func play(_ video: Video, from results: [Video]) {
        player?.play(video, queue: results, at: results.firstIndex(where: { $0.id == video.id }) ?? 0)
    }
}
