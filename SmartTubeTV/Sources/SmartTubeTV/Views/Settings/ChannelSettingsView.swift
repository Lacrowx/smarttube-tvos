import SmartTubeCore
import SwiftUI

// MARK: - ChannelSettingsView

/// What is set for single channels: the speeds picked in the player, and the channels SponsorBlock skips
/// nothing on. Select takes a channel off its list.
struct ChannelSettingsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.settingsCategory) private var category

    var body: some View {
        let speeds = store.settings.channelPlaybackSpeeds
        let excluded = store.settings.sponsorBlockExcludedChannels
        SettingsPageLayout(category: category) {
            Text("Channel Settings")
        } content: {
            Form {
                if speeds.isEmpty, excluded.isEmpty {
                    EmptyStateView(
                        symbol: AppSymbol.personCircle, title: "No Channel Settings",
                        message:
                            "Pick another speed in the player, or open a channel and select \u{201C}Skip Sponsors: On\u{201D}, to see the channel here."
                    )
                    .keepsBackInApp()
                }
                ChannelListSection(
                    title: "Remembered Speeds", footer: "Select a channel to forget its speed.",
                    channels: store.settings.channelsWithSpeed, detail: { speeds[$0].map(playbackSpeedLabel) },
                    onSelect: { store.settings.forgetPlaybackSpeed(ofChannel: $0) })
                ChannelListSection(
                    title: "Excluded from SponsorBlock", footer: "Select a channel to skip sponsors on it again.",
                    channels: excluded,
                    onSelect: { store.settings.sponsorBlockExcludedChannels.removeValue(forKey: $0) })
            }
            .unclippedFocusedRows()
        }
        .task { await store.fetchMissingSpeedChannelNames(from: api) }
    }
}
