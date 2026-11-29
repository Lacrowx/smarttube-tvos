#if os(tvOS)
import SmartTubeIOSCore
import SwiftUI

// MARK: - TVHomeRowsSettingsView
//
// Settings › Home Rows: which rows tvOS Home shows. The featured videos at the top are always on.

struct TVHomeRowsSettingsView: View {
    @Environment(SettingsStore.self) private var store

    var body: some View {
        Form {
            Section {
                ForEach(HomeRowKind.allCases, id: \.self) { kind in
                    Toggle(kind.settingsTitle, isOn: binding(for: kind))
                        .accessibilityIdentifier(AccessibilityID.settingsHomeRow(kind.rawValue))
                }
            } footer: {
                Text("Recommended for You and Because You Watched leave out channels you subscribe to.")
            }
            let hidden = store.settings.tvHiddenBecauseYouWatched.count
            if hidden > 0 {
                Section {
                    Button("Show Hidden Rows Again") { store.settings.tvHiddenBecauseYouWatched = [] }
                        .accessibilityIdentifier(AccessibilityID.settingsShowHiddenRows)
                } footer: {
                    Text(
                        hidden == 1
                            ? "1 Because You Watched row is hidden."
                            : "\(hidden) Because You Watched rows are hidden.")
                }
            }
        }
        .navigationTitle("Home Rows")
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
#endif
