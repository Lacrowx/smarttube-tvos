import SmartTubeCore
import SwiftUI

// MARK: - TVAddOwnRowView
//
// Settings › Home Layout › Add or Remove Rows and Settings › Sidebar › Add or Remove Entries: the
// channels the viewer follows, their playlists, a topic to search for (Home) or the pinned videos
// (sidebar), and what of each is there already. Other channels and playlists are added on their own
// page (`AddToLayoutButton`), videos from their card's menu.

struct TVAddOwnRowView<Source: EditableRowSource>: View {
    let kind: OwnRowKind

    var body: some View {
        switch kind {
        case .channel: OwnRowChoices<Source>(section: .channels)
        case .playlist: OwnRowChoices<Source>(section: .playlists)
        case .topic: HomeTopicForm()
        case .video: PinnedVideoChoices()
        }
    }

    /// The layout's rows first, those it shows before those switched off, then the rest of the
    /// library. Rows the library doesn't have are here too: nothing else would remove them.
    nonisolated static func choices(layout: [RowLayout<Source>.Row], library: [Source]) -> [Source] {
        let rows = layout.filter(\.isOn) + layout.filter { !$0.isOn }
        var listed = Set<String>()
        return (rows.map(\.source) + library).filter { listed.insert($0.id).inserted }
    }
}

// MARK: - Channels and playlists

/// Select puts a channel or playlist on Home or in the sidebar, ticked then, or takes it off again.
private struct OwnRowChoices<Source: EditableRowSource>: View {
    let section: LibraryView.LibrarySection
    @Environment(SettingsStore.self) private var store
    @Environment(AuthService.self) private var auth
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.settingsCategory) private var category
    @State private var model = LazyModel<LibraryViewModel>()
    private var vm: LibraryViewModel { model { LibraryViewModel(api: api, section: section.model) } }
    /// The layout's rows as the page opened: each keeps its place while the viewer ticks and unticks.
    @State private var layoutWhenOpened: [RowLayout<Source>.Row]?

    private var sources: [Source] {
        let library: [Source] =
            section == .channels
            ? vm.channels.map { .channel(id: $0.id, title: $0.title) }
            : vm.videos.map { .playlist(id: $0.id, title: $0.title) }
        return TVAddOwnRowView.choices(layout: layoutWhenOpened ?? layoutRows, library: library)
    }

    private var layoutRows: [RowLayout<Source>.Row] {
        store.settings[keyPath: Source.layout].rows.filter {
            $0.source.ownKind == (section == .channels ? .channel : .playlist)
        }
    }

    var body: some View {
        SettingsPageLayout(category: category) {
            Text(section.title)
        } content: {
            if !sources.isEmpty {
                list
            } else if needsSignIn {
                EmptyStateView(symbol: section.icon, title: section.signInPrompt)
            } else if vm.isAwaitingContent {
                PageSpinner()
            } else {
                EmptyStateView(symbol: section.icon, title: "Nothing here yet")
            }
        }
        .task(id: auth.accessToken) {
            await vm.updateAuthToken(auth.tokenForFeeds())
            if !needsSignIn { vm.loadIfNeeded() }
        }
        .onAppear {
            if layoutWhenOpened == nil { layoutWhenOpened = layoutRows }
        }
    }

    /// Signed out there are followed channels, but no playlists.
    private var needsSignIn: Bool { section == .playlists && !auth.isSignedIn }

    private var list: some View {
        Form {
            Section {
                ForEach(sources) { source in
                    let isShown = store.settings.isShown(source)
                    OwnRowChoice(source: source, isChosen: isShown) {
                        store.settings.setShown(!isShown, source)
                    }
                }
            } footer: {
                Text(section == .channels ? Source.texts.otherChannelHint : Source.texts.otherPlaylistHint)
            }
        }
        .unclippedFocusedRows()
    }
}

private struct OwnRowChoice<Source: EditableRowSource>: View {
    let source: Source
    let isChosen: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack {
                source.title.lineLimit(1)
                Spacer()
                if isChosen { Image(systemName: AppSymbol.checkmark) }
            }
            .platterLabelColor()
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier(Source.editorRowID(source.id))
    }
}

// MARK: - Topic

private struct HomeTopicForm: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.settingsCategory) private var category
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var order = HomeTopicOrder.newest

    private var topics: [HomeRowSource] {
        store.settings.tvHomeLayout.rows.map(\.source).filter { if case .topic = $0 { true } else { false } }
    }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        SettingsPageLayout(category: category) {
            Text("Topic")
        } content: {
            Form {
                Section {
                    TextField("For example Cooking", text: $query)
                        .accessibilityIdentifier(AccessibilityID.settingsHomeTopicField)
                    SettingsPicker("Videos", selection: $order, options: HomeTopicOrder.allCases) { Text($0.title) }
                } footer: {
                    if order == .liveNow {
                        Text("Shows live streams that YouTube finds for the topic.")
                    } else {
                        Text("Shows videos of the last month that YouTube finds for the topic.")
                    }
                }
                Button {
                    store.settings.setOnHome(true, .topic(trimmedQuery, order: order))
                    dismiss()
                } label: {
                    Text("Add to Home").platterLabelColor()
                }
                .disabled(trimmedQuery.isEmpty)
                .opacity(trimmedQuery.isEmpty ? 0.5 : 1)
                .accessibilityIdentifier(AccessibilityID.settingsHomeTopicAdd)
                if !topics.isEmpty {
                    Section("On Home") {
                        ForEach(topics) { topic in
                            OwnRowChoice(source: topic, isChosen: true) {
                                store.settings.setOnHome(false, topic)
                            }
                        }
                    }
                }
            }
            .unclippedFocusedRows()
        }
    }
}

// MARK: - Videos

/// The pinned videos; Select takes one out of the sidebar.
private struct PinnedVideoChoices: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.settingsCategory) private var category

    private var videos: [SidebarEntry] {
        store.settings.tvSidebarLayout.rows.map(\.source).filter { $0.ownKind == .video }
    }

    var body: some View {
        SettingsPageLayout(category: category) {
            Text("Videos")
        } content: {
            Form {
                Section {
                    ForEach(videos) { video in
                        OwnRowChoice(source: video, isChosen: true) {
                            store.settings.setInSidebar(false, video)
                        }
                    }
                } footer: {
                    Text("To add a video, press and hold its card and select “Add to Sidebar”.")
                }
            }
            .unclippedFocusedRows()
        }
    }
}
