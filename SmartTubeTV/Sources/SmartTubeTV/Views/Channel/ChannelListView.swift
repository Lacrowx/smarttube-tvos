import SmartTubeCore
import SwiftUI

// MARK: - ChannelListView
//
// Shown under the Channels chip in Library.
// Mirrors the Android ChannelsBrowseFragment channel row layout.

struct ChannelListView: View {
    let channels: [Channel]
    let onSelect: (Channel) -> Void

    var body: some View {
        // Standard list rows: the system focus platter instead of a hand-made highlight.
        List(channels) { channel in
            Button {
                onSelect(channel)
            } label: {
                ChannelListRow(channel: channel)
            }
        }
        .unclippedFocusedRows()
        .focusSection()
    }
}

// MARK: - ChannelListRow

private struct ChannelListRow: View {
    let channel: Channel

    var body: some View {
        HStack(spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.title.isEmpty ? String(localized: "Unknown channel") : channel.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let count = channel.subscriberCount {
                    Text(count)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Image(systemName: AppSymbol.chevronRight)
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private var avatar: some View {
        AvatarImage(url: channel.thumbnailURL, size: 48)
    }
}
