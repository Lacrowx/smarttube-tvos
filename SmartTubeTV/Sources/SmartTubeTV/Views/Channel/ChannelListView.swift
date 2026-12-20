import SmartTubeCore
import SwiftUI

// MARK: - ChannelListView
//
// The Library's Channels section.

struct ChannelListView: View {
    let channels: [Channel]
    let onSelect: (Channel) -> Void
    @Environment(\.cardDensity) private var density

    var body: some View {
        ScrollView {
            TVCardGrid(items: channels, columns: density.columns(TVChannelCard.columns)) { channel, width in
                TVChannelCard(channel: channel, width: width) { onSelect(channel) }
            }
            .padding(.horizontal)
            .padding(.top, 20)
        }
    }
}
