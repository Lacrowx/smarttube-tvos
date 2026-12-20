import SmartTubeCore
import SwiftUI

// MARK: - TVSidebarSettingsView
//
// Settings › Interface › Sidebar: the sidebar's entries in the viewer's order (`RowLayoutEditor`), and
// the channels, playlists and videos pinned to it. Settings itself is always there, above the Pinned
// heading.

struct TVSidebarSettingsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.settingsCategory) private var category
    @State private var focusedEntry: SidebarEntry.ID?

    var body: some View {
        @Bindable var store = store
        SettingsPageLayout(category: category, sample: AnyView(SidebarSample(currentEntry: focusedEntry))) {
            Text("Sidebar")
        } content: {
            RowLayoutEditor(layout: $store.settings.tvSidebarLayout, focusedRow: $focusedEntry) {
                Section {
                    Toggle("Group Pinned Entries", isOn: $store.settings.tvSidebarGroupsPinned)
                        .accessibilityIdentifier(AccessibilityID.settingsSidebarGroupsPinned)
                } footer: {
                    Text(
                        "Pinned channels, playlists and videos go under a heading of their own, below the app’s pages.")
                }
            } below: {
                addSection
            }
        }
    }

    private var addSection: some View {
        Section("Add or Remove Entries") {
            NavigationLink("Channel", value: SettingsRoute.addSidebarEntry(.channel))
                .accessibilityIdentifier(AccessibilityID.settingsAddSidebarChannel)
            NavigationLink("Playlist", value: SettingsRoute.addSidebarEntry(.playlist))
                .accessibilityIdentifier(AccessibilityID.settingsAddSidebarPlaylist)
            NavigationLink("Videos", value: SettingsRoute.addSidebarEntry(.video))
                .accessibilityIdentifier(AccessibilityID.settingsAddSidebarVideo)
        }
    }
}
