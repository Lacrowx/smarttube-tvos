import SmartTubeCore
import SwiftUI

// MARK: - TVAddHomeRowView
//
// Settings › Home Layout › Add or Remove Rows: the channels the viewer follows, their playlists, or a
// topic to search for, and what of each is on Home already. Other channels and playlists are added on
// their own page (`AddToHomeButton`).

struct TVAddHomeRowView: View {
    enum Kind: Hashable { case channel, playlist, topic }

    let kind: Kind

    var body: some View {
        switch kind {
        case .channel: HomeRowChoices(section: .channels)
        case .playlist: HomeRowChoices(section: .playlists)
        case .topic: HomeTopicForm()
        }
    }
}

// MARK: - Channels and playlists

/// Select puts a channel or playlist on Home, ticked then, or takes it off again.
private struct HomeRowChoices: View {
    let section: LibraryView.LibrarySection
    @Environment(SettingsStore.self) private var store
    @Environment(AuthService.self) private var auth
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.settingsCategory) private var category
    @State private var model = LazyModel<LibraryViewModel>()
    private var vm: LibraryViewModel { model { LibraryViewModel(api: api, section: section.model) } }

    private var sources: [HomeRowSource] {
        let library: [HomeRowSource] =
            section == .channels
            ? vm.channels.map { .channel(id: $0.id, title: $0.title) }
            : vm.videos.map { .playlist(id: $0.id, title: $0.title) }
        let ids = Set(library.map(\.id))
        return addedElsewhere.filter { !ids.contains($0.id) } + library
    }

    /// Home's rows of this kind that the library doesn't have: without them here nothing would remove them.
    private var addedElsewhere: [HomeRowSource] {
        store.settings.tvHomeLayout.rows.map(\.source).filter {
            switch $0 {
            case .channel: return section == .channels
            case .playlist: return section == .playlists
            default: return false
            }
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
    }

    /// Signed out there are followed channels, but no playlists.
    private var needsSignIn: Bool { section == .playlists && !auth.isSignedIn }

    private var list: some View {
        Form {
            Section {
                ForEach(sources) { source in
                    let isOnHome = store.settings.isOnHome(source)
                    HomeRowChoice(source: source, isOnHome: isOnHome) {
                        store.settings.setOnHome(!isOnHome, source)
                    }
                }
            } footer: {
                Text(
                    section == .channels
                        ? "To add another channel, open it and select “Add to Home”."
                        : "To add another playlist, open it and select “Add to Home”.")
            }
        }
        .unclippedFocusedRows()
    }
}

private struct HomeRowChoice: View {
    let source: HomeRowSource
    let isOnHome: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack {
                source.title.lineLimit(1)
                Spacer()
                if isOnHome { Image(systemName: AppSymbol.checkmark) }
            }
            .platterLabelColor()
        }
        .accessibilityAddTraits(isOnHome ? .isSelected : [])
        .accessibilityIdentifier(AccessibilityID.settingsHomeRow(source.id))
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
                    Text("Shows videos of the last month that YouTube finds for the topic.")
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
                            HomeRowChoice(source: topic, isOnHome: true) {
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

// MARK: - AddToHomeButton

/// On a channel's or a playlist's page: puts it on Home as a row, or takes it off.
struct AddToHomeButton: View {
    let source: HomeRowSource
    @Environment(SettingsStore.self) private var store
    @State private var isChoosingPlace = false

    var body: some View {
        let isOnHome = store.settings.isOnHome(source)
        Button {
            if isOnHome { store.settings.setOnHome(false, source) } else { isChoosingPlace = true }
        } label: {
            Label(
                isOnHome ? "On Home" : "Add to Home",
                systemImage: isOnHome ? AppSymbol.isOnHome : AppSymbol.addToHome
            )
            .font(.headline)
            // Long in some languages, and the channel page's other buttons share the line.
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .secondaryActionButtonStyle()
        .accessibilityHint(isOnHome ? "Remove from Home" : "Add to Home")
        .accessibilityIdentifier(AccessibilityID.addToHomeButton)
        .sheet(isPresented: $isChoosingPlace) {
            AddToHomeSheet(source: source, layout: store.settings.tvHomeLayout)
        }
    }
}

/// Where the new row goes among Home's rows. Back leaves Home as it was.
private struct AddToHomeSheet: View {
    let source: HomeRowSource
    @Environment(SettingsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var layout: HomeLayout

    init(source: HomeRowSource, layout: HomeLayout) {
        self.source = source
        var layout = layout
        layout.show(source)
        _layout = State(initialValue: layout)
    }

    var body: some View {
        VStack(spacing: 40) {
            Text("Add to Home")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            HomeLayoutEditor(layout: $layout, placing: source) {
                store.settings.tvHomeLayout = layout
                dismiss()
            }
        }
        .padding(50)
        // The sheet fits its content, and a Form has no size of its own.
        .frame(width: 1000, height: 860)
    }
}
