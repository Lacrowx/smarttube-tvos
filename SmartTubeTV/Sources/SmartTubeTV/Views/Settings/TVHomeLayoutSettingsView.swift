import SmartTubeCore
import SwiftUI

// MARK: - TVHomeLayoutSettingsView
//
// Settings › Home Layout: how tvOS Home looks, and its rows in the viewer's order (`RowLayoutEditor`).

struct TVHomeLayoutSettingsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.settingsCategory) private var category
    @State private var focusedRow: HomeRowSource.ID?

    var body: some View {
        @Bindable var store = store
        SettingsPageLayout(category: category, sample: AnyView(HomeLayoutSample(currentRow: focusedRow))) {
            Text("Home Layout")
        } content: {
            RowLayoutEditor(layout: $store.settings.tvHomeLayout, focusedRow: $focusedRow) {
                lookSection
            } below: {
                addSection
                editSection
            }
        }
    }

    // MARK: - Look

    private var lookSection: some View {
        @Bindable var store = store
        return Section {
            Toggle("Featured Videos", isOn: $store.settings.tvShowFeatured)
                .accessibilityIdentifier(AccessibilityID.settingsShowFeatured)
            SettingsPicker(
                "Card Size", selection: $store.settings.tvHomeCardSize, options: HomeCardSize.allCases
            ) { Text($0.title) }
            .showingSample { size in HomeLayoutSample { $0.tvHomeCardSize = size } }
            .accessibilityIdentifier(AccessibilityID.settingsHomeCardSize)
            SettingsPicker(
                "See All Card", selection: $store.settings.tvHomeSeeAll, options: HomeSeeAllPosition.allCases
            ) { Text($0.title) }
            .showingSample { position in HomeLayoutSample { $0.tvHomeSeeAll = position } }
            .accessibilityIdentifier(AccessibilityID.settingsHomeSeeAllPosition)
            SettingsPicker(
                "Videos per Line", selection: $store.settings.tvHomeGridColumns,
                options: AppSettings.homeGridColumnOptions
            ) { Text(CardDensity(store.settings).columns($0), format: .number) }
            .showingSample { columns in
                HomeLayoutSample(currentRow: HomeRowKind.recommended.rawValue) { $0.tvHomeGridColumns = columns }
            }
            .accessibilityIdentifier(AccessibilityID.settingsHomeGridColumns)
        } footer: {
            Text("Videos per Line is for Recommended for You, which is an endless grid while it is the last row.")
        }
    }

    // MARK: - Add and edit

    private var addSection: some View {
        Section("Add or Remove Rows") {
            NavigationLink("Channel", value: SettingsRoute.addHomeRow(.channel))
                .accessibilityIdentifier(AccessibilityID.settingsAddHomeChannel)
            NavigationLink("Playlist", value: SettingsRoute.addHomeRow(.playlist))
                .accessibilityIdentifier(AccessibilityID.settingsAddHomePlaylist)
            NavigationLink("Topic", value: SettingsRoute.addHomeRow(.topic))
                .accessibilityIdentifier(AccessibilityID.settingsAddHomeTopic)
        }
    }

    @ViewBuilder private var editSection: some View {
        let ownRows = store.settings.tvHomeLayout.rows.filter { !$0.source.isBuiltIn }
        if !ownRows.isEmpty {
            Section("Edit Your Rows") {
                ForEach(ownRows) { row in
                    NavigationLink(value: SettingsRoute.editHomeRow(row.source)) { row.title.lineLimit(1) }
                        .accessibilityIdentifier(AccessibilityID.settingsEditHomeRow(row.id))
                }
            }
        }
    }
}
