import SmartTubeCore
import SwiftUI

/// How many channels the downloaded AiSList has and when it was downloaded, below Hide AI Channels.
struct AIChannelListRow: View {
    @Environment(AIChannelStore.self) private var aiChannels

    var body: some View {
        LabeledContent {
            if let count = aiChannels.channelCount, let date = aiChannels.lastDownload {
                Text("\(count.formatted()) channels, updated \(date.formatted(date: .abbreviated, time: .shortened))")
            } else if aiChannels.isDownloading {
                Text("Downloading…")
            } else {
                Text("Not downloaded")
            }
        } label: {
            Text(verbatim: "AiSList")  // verbatim: the list's name
        }
        .accessibilityIdentifier(AccessibilityID.settingsAIChannelList)
    }
}
