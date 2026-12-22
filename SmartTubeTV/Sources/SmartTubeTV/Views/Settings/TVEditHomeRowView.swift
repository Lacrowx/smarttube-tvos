import SmartTubeCore
import SwiftUI

// MARK: - TVEditHomeRowView
//
// Settings › Home Layout › Edit Your Rows: another name for one of the viewer's own rows, and what a
// topic searches for. The row keeps its place on Home.

struct TVEditHomeRowView: View {
    let source: HomeRowSource
    @Environment(SettingsStore.self) private var store
    @Environment(\.settingsCategory) private var category
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var topic: HomeTopicFields.Topic?

    init(source: HomeRowSource, name: String?) {
        self.source = source
        _name = State(initialValue: name ?? "")
        _topic = State(initialValue: HomeTopicFields.Topic(source))
    }

    private var editedSource: HomeRowSource? {
        guard let topic else { return source }
        return topic.source
    }

    var body: some View {
        SettingsPageLayout(category: category) {
            store.settings.tvHomeLayout.title(of: source)
        } content: {
            Form {
                Section("Name") {
                    TextField(text: $name) { (editedSource ?? source).title }
                        .accessibilityIdentifier(AccessibilityID.settingsHomeRowName)
                }
                if let topic = Binding($topic) { HomeTopicFields(topic: topic) }
                Button {
                    guard let editedSource else { return }
                    store.settings.tvHomeLayout.edit(source, to: editedSource, name: name)
                    dismiss()
                } label: {
                    Text("Save").platterLabelColor()
                }
                .disabled(editedSource == nil)
                .opacity(editedSource == nil ? 0.5 : 1)
                .accessibilityIdentifier(AccessibilityID.settingsHomeRowSave)
            }
            .unclippedFocusedRows()
        }
    }
}

// MARK: - HomeTopicFields

/// What a topic's row searches for: when it is added, and when it is edited.
struct HomeTopicFields: View {
    struct Topic {
        var query = ""
        var order = HomeTopicOrder.newest
        var period = HomeTopicPeriod.month

        /// nil while there is nothing to search for.
        var source: HomeRowSource? {
            let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
            return query.isEmpty ? nil : .topic(query, order: order, period: period)
        }
    }

    @Binding var topic: Topic

    var body: some View {
        Section {
            TextField("For example Cooking", text: $topic.query)
                .accessibilityIdentifier(AccessibilityID.settingsHomeTopicField)
            SettingsPicker("Videos", selection: $topic.order, options: HomeTopicOrder.allCases) { Text($0.title) }
            if topic.order != .liveNow {
                SettingsPicker("Upload date", selection: $topic.period, options: HomeTopicPeriod.allCases) {
                    Text($0.title)
                }
                .accessibilityIdentifier(AccessibilityID.settingsHomeTopicPeriod)
            }
        } header: {
            Text("Topic")
        } footer: {
            if topic.order == .liveNow {
                Text("Shows live streams that YouTube finds for the topic.")
            } else {
                Text("Shows videos that YouTube finds for the topic.")
            }
        }
    }
}

extension HomeTopicFields.Topic {
    init?(_ source: HomeRowSource) {
        guard case .topic(let query, let order, let period) = source else { return nil }
        self.init(query: query, order: order, period: period)
    }
}
