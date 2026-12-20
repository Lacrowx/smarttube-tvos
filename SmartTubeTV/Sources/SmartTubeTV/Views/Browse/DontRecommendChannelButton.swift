import SmartTubeCore
import SwiftUI

// MARK: - DontRecommendChannelButton
//
// "Don't Recommend Channel" in a card's context menu. The channel goes on the local block list
// (`AppSettings.blockedChannels`), which Home, the Library feeds and Search leave out on every
// load, signed in or out; Settings › Home & Feeds › Blocked Channels takes it off again. Signed
// in, YouTube is told as well.

struct DontRecommendChannelButton: View {
    let video: Video

    @Environment(AuthService.self) private var authService
    @Environment(SettingsStore.self) private var store
    @Environment(VideoChannelStore.self) private var videoChannels
    @Environment(\.innerTubeAPI) private var api

    var body: some View {
        if let channelId = videoChannels.channelId(of: video) {
            Button(role: .destructive) {
                store.settings.blockedChannels[channelId] = video.channelTitle
                NotificationCenter.default.post(
                    name: .hideChannelFromFeed, object: nil, userInfo: ["channelId": channelId])
                // The feeds go by the video's own channel ID, which a looked-up channel isn't.
                NotificationCenter.default.post(
                    name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": video.id])
                guard authService.isSignedIn else { return }
                Task { try? await api.sendFeedback(for: video, iconType: "BLOCK_CHANNEL") }
            } label: {
                Label("Don't Recommend Channel", systemImage: AppSymbol.blockChannel)
            }
        }
    }
}
