import SmartTubeCore
import SwiftUI

// MARK: - TVHomeRowsSettingsView
//
// Settings › Home Rows: whether tvOS Home starts with the featured videos, and which rows it shows.

struct TVHomeRowsSettingsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.settingsCategory) private var category

    var body: some View {
        SettingsPageLayout(category: category) {
            Text("Home Rows")
        } content: {
            Form {
                Section {
                    Toggle("Featured Videos", isOn: Bindable(store).settings.tvShowFeatured)
                        .accessibilityIdentifier(AccessibilityID.settingsShowFeatured)
                    ForEach(HomeRowKind.switchable, id: \.self) { kind in
                        Toggle(LocalizedStringKey(kind.settingsTitle), isOn: binding(for: kind))
                            .accessibilityIdentifier(AccessibilityID.settingsHomeRow(kind.rawValue))
                    }
                }
            }
            .unclippedFocusedRows()
        }
    }

    private func binding(for kind: HomeRowKind) -> Binding<Bool> {
        Binding(
            get: { store.settings.tvHomeRows.contains(kind) },
            set: { isOn in
                if isOn {
                    store.settings.tvHomeRows.insert(kind)
                } else {
                    store.settings.tvHomeRows.remove(kind)
                }
            })
    }
}
