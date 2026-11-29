#if os(tvOS)
import SmartTubeIOSCore
import SwiftUI

// MARK: - TVSearchView
//
// tvOS search on the system `.searchable` screen: the keyboard sits at the top and the results
// update below while typing; history and YouTube's suggestions appear as search suggestions.
// Only a submitted search is saved to the history. iOS and macOS keep `SearchView`.

struct TVSearchView: View {
    @Environment(SearchViewModel.self) private var vm
    @Environment(\.innerTubeAPI) private var api
    @Environment(SettingsStore.self) private var store
    @State private var selectedVideo: Video?
    @State private var channelDestination: ChannelDestination?
    @State private var showFilterSheet = false

    /// Pause after the last keystroke before searching.
    private static let liveSearchDelay: Duration = .milliseconds(600)
    private static let historySuggestionCount = 5

    var body: some View {
        @Bindable var vm = vm
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !vm.query.isEmpty {
                    filterBar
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
        .task(id: vm.query) {
            await vm.updateSuggestions(for: vm.query)
            guard !vm.query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            try? await Task.sleep(for: Self.liveSearchDelay)
            guard !Task.isCancelled else { return }
            vm.search(recordHistory: false)
        }
        .navigationDestination(item: $selectedVideo) { video in
            PlayerView(video: video, api: api)
        }
        .navigationDestination(item: $channelDestination) { destination in
            ChannelView(channelId: destination.channelId)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openChannel)) { note in
            guard let channelId = note.userInfo?["channelId"] as? String, !channelId.isEmpty else { return }
            channelDestination = ChannelDestination(channelId: channelId)
        }
        .sheet(isPresented: $showFilterSheet) {
            SearchFilterSheet(current: vm.filter) { vm.applyFilter($0) }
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
        let results = displayResults
        if vm.isLoading && results.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
        } else if !results.isEmpty {
            VideoGridSection(
                videos: results,
                onSelect: { play($0, from: results) },
                loadMore: vm.loadMore
            )
            .accessibilityIdentifier(AccessibilityID.searchResults)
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

    private var displayResults: [Video] {
        let settings = store.settings
        return vm.results
            .filter { !settings.hideShorts || !$0.isShort }
            .filter { !settings.hideLiveShorts || !($0.isLive && $0.isShort) }
            .filter { !settings.hideVideoPremieres || !$0.isUpcoming }
    }

    private func play(_ video: Video, from results: [Video]) {
        Task { @MainActor in
            await CurrentQueueStore.shared.replaceAll(with: results)
            let start = results.firstIndex(where: { $0.id == video.id }) ?? 0
            selectedVideo = await CurrentQueueStore.shared.videoAt(index: start) ?? video
        }
    }

    // MARK: - Filters (glass)

    private var filterBar: some View {
        GlassEffectContainer(spacing: 16) {
            HStack(spacing: 16) {
                Button {
                    showFilterSheet = true
                } label: {
                    Label("Filters", systemImage: AppSymbol.filter)
                }
                .buttonStyle(.glass)
                .accessibilityIdentifier(AccessibilityID.searchFilterButton)
                ForEach(activeFilters, id: \.label) { filter in
                    Button {
                        vm.applyFilter(filter.cleared)
                    } label: {
                        Label(filter.label, systemImage: AppSymbol.xmark)
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.glassProminent)
                    .accessibilityHint("Removes this filter")
                }
            }
        }
        .focusSection()
    }

    /// The filters that differ from the default, each with the filter set it leaves when removed.
    private var activeFilters: [(label: String, cleared: SearchFilter)] {
        let current = vm.filter
        var result: [(String, SearchFilter)] = []
        if current.sortOrder != .relevance {
            var cleared = current
            cleared.sortOrder = .relevance
            result.append((current.sortOrder.label, cleared))
        }
        if current.uploadDate != .anytime {
            var cleared = current
            cleared.uploadDate = .anytime
            result.append((current.uploadDate.label, cleared))
        }
        if current.type != .any {
            var cleared = current
            cleared.type = .any
            result.append((current.type.label, cleared))
        }
        if current.duration != .any {
            var cleared = current
            cleared.duration = .any
            result.append((current.duration.label, cleared))
        }
        return result
    }
}
#endif
