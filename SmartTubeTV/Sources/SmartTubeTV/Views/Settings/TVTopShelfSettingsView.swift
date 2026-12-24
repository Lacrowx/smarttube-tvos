import SmartTubeCore
import SwiftUI

// MARK: - TVTopShelfSettingsView
//
// Settings › Interface › Top Shelf: which of Home's rows it shows, in the order they have on Home, or
// which rows take turns in a single one.

struct TVTopShelfSettingsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.settingsCategory) private var category
    @FocusState private var focused: TopShelfSample.Part?

    private var home: HomeLayout { store.settings.tvHomeLayout }

    var body: some View {
        @Bindable var store = store
        SettingsPageLayout(category: category, sample: AnyView(TopShelfSample(current: focused))) {
            Text("Top Shelf")
        } content: {
            Form {
                Section {
                    Toggle("One Mixed Row", isOn: $store.settings.tvTopShelf.isMixed)
                        .accessibilityIdentifier(AccessibilityID.settingsTopShelfMixed)
                } footer: {
                    Text(
                        "The Apple TV shows your choice above its apps while SmartTube is selected in the top row of the Home Screen. The videos change when you open SmartTube."
                    )
                }
                if store.settings.tvTopShelf.isMixed { spotsSection } else { rowsSection }
            }
            .unclippedFocusedRows()
        }
    }

    private var rowsSection: some View {
        Section("Rows") {
            ForEach(TopShelfLayout.choices(in: home)) { source in
                Toggle(isOn: isShown(source)) { home.title(of: source).lineLimit(1) }
                    .focused($focused, equals: .row(source.id))
                    .accessibilityIdentifier(AccessibilityID.settingsTopShelfRow(source.id))
            }
        }
    }

    private var spotsSection: some View {
        Section {
            ForEach(Array(TopShelfLayout.spotTitles.enumerated()), id: \.offset) { index, title in
                SettingsPicker(selection: spot(index), options: TopShelfLayout.choices(in: home)) {
                    home.title(of: $0).lineLimit(1)
                } label: {
                    Text(title)
                }
                .showingSample { option in TopShelfSample(current: .spot(index)) { $0.setSpot(index, to: option) } }
                .focused($focused, equals: .spot(index))
                .accessibilityIdentifier(AccessibilityID.settingsTopShelfSpot(index))
            }
        } header: {
            Text("Videos")
        } footer: {
            Text("The order repeats. When a row has no more videos, the next one takes its place.")
        }
    }

    private func isShown(_ source: HomeRowSource) -> Binding<Bool> {
        Binding(
            get: { store.settings.tvTopShelf.rows.contains(source.id) },
            set: { store.settings.tvTopShelf.setShown($0, source.id) })
    }

    private func spot(_ index: Int) -> Binding<HomeRowSource> {
        Binding(
            get: { store.settings.tvTopShelf.spots(in: home)[index] },
            set: { store.settings.tvTopShelf.setSpot(index, to: $0) })
    }
}

extension TopShelfLayout {
    static let spotTitles: [LocalizedStringResource] = ["First Video", "Second Video", "Third Video"]

    mutating func setShown(_ isShown: Bool, _ id: HomeRowSource.ID) {
        if isShown { rows.insert(id) } else { rows.remove(id) }
    }
}
