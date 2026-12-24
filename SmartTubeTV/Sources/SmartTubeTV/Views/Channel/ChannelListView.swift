import SmartTubeCore
import SwiftUI

// MARK: - ChannelListView
//
// The Library's Channels section.

struct ChannelListView: View {
    let channels: [Channel]
    let onSelect: (Channel) -> Void
    @Environment(\.cardSize) private var cardSize

    var body: some View {
        ScrollView {
            TVCardGrid(items: channels, columns: cardSize.columns(TVChannelCard.columns)) { channel, width in
                TVChannelCard(channel: channel, width: width) { onSelect(channel) }
            }
            .padding(.horizontal)
            .padding(.top, 20)
        }
    }
}
