import SmartTubeCore
import SwiftUI

// MARK: - ChannelListSettingsView
//
// A list of channels kept in a setting (channel ID → title), such as the channels SponsorBlock
// skips nothing on or the blocked channels. Each row is a button: Select takes the channel off
// the list. tvOS has no swipe-to-delete.

struct ChannelListSettingsView: View {
    let title: LocalizedStringKey
    let emptyTitle: LocalizedStringKey
    let emptyDescription: LocalizedStringKey
    let emptySymbol: String
    /// Under the rows: what Select does.
    let footer: LocalizedStringKey
    @Binding var channels: [String: String]

    var body: some View {
        let sorted = channels.sorted { $0.value.localizedCompare($1.value) == .orderedAscending }
        List {
            if sorted.isEmpty {
                ContentUnavailableView(
                    emptyTitle, systemImage: emptySymbol, description: Text(emptyDescription))
            } else {
                Section {
                    ForEach(sorted, id: \.key) { channelId, channelTitle in
                        Button {
                            channels.removeValue(forKey: channelId)
                        } label: {
                            Text(verbatim: channelTitle.isEmpty ? channelId : channelTitle)  // verbatim: a name
                                .platterLabelColor()
                        }
                        .accessibilityIdentifier(AccessibilityID.settingsChannelRow(channelId))
                    }
                } footer: {
                    Text(footer)
                }
            }
        }
        .unclippedFocusedRows()
        .navigationTitle(title)
    }
}
