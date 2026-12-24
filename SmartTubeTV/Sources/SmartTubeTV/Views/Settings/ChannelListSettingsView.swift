import SmartTubeCore
import SwiftUI

// MARK: - ChannelListSettingsView
//
// A list of channels kept in a setting (channel ID → title): the blocked channels. Each row is a button: Select takes the channel off
// the list. tvOS has no swipe-to-delete.

struct ChannelListSettingsView: View {
    let title: LocalizedStringKey
    let emptyTitle: LocalizedStringKey
    let emptyDescription: LocalizedStringKey
    let emptySymbol: String
    /// Under the rows: what Select does.
    let footer: LocalizedStringKey
    @Binding var channels: [String: String]
    @Environment(\.settingsCategory) private var category

    var body: some View {
        SettingsPageLayout(category: category) {
            Text(title)
        } content: {
            Form {
                if channels.isEmpty {
                    EmptyStateView(symbol: emptySymbol, title: emptyTitle, message: emptyDescription)
                        .keepsBackInApp()
                }
                ChannelListSection(footer: footer, channels: channels) { channels.removeValue(forKey: $0) }
            }
            .unclippedFocusedRows()
        }
    }
}

/// The rows of such a list; nothing while it is empty.
struct ChannelListSection: View {
    var title: LocalizedStringKey?
    let footer: LocalizedStringKey
    let channels: [String: String]
    /// At the end of a channel's row.
    var detail: (String) -> String? = { _ in nil }
    let onSelect: (String) -> Void

    var body: some View {
        let sorted = channels.sorted { $0.value.localizedCompare($1.value) == .orderedAscending }
        if !sorted.isEmpty {
            Section {
                ForEach(sorted, id: \.key) { channelId, channelTitle in
                    Button {
                        onSelect(channelId)
                    } label: {
                        LabeledContent {
                            if let detail = detail(channelId) { Text(verbatim: detail) }  // verbatim: a number
                        } label: {
                            Text(verbatim: channelTitle.isEmpty ? channelId : channelTitle)  // verbatim: a name
                        }
                        .platterLabelColor()
                    }
                    .accessibilityIdentifier(AccessibilityID.settingsChannelRow(channelId))
                }
            } header: {
                if let title { Text(title) }
            } footer: {
                Text(footer)
            }
        }
    }
}
