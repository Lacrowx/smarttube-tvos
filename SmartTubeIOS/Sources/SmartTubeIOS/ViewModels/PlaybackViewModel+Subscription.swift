import Foundation
import SmartTubeIOSCore

// MARK: - Subscribe to the playing video's channel
//
// The state and the request live in `SubscriptionStateStore`, shared with the channel page.
// The player adds what its signed-in `/next` response said (`reportedSubscription`).

extension PlaybackViewModel {

    /// The playing video's channel (`UC…` ID), when known.
    var currentChannelId: String? {
        let channelId = playerInfo?.video.channelId ?? currentVideo?.channelId
        return channelId?.isEmpty == false ? channelId : nil
    }

    /// Whether the account subscribes to the playing video's channel (unknown counts as not);
    /// `nil` when signed out or the channel isn't known.
    var subscribedToCurrentChannel: Bool? {
        guard hasAuthToken, let channelId = currentChannelId else { return nil }
        return SubscriptionStateStore.shared.isSubscribed(to: channelId, reported: reportedSubscribed) ?? false
    }

    /// Subscribes to or unsubscribes from the playing video's channel: the menu changes at once
    /// and changes back (with a log line) if the request fails.
    func toggleSubscription() {
        guard hasAuthToken, let channelId = currentChannelId else { return }
        let reported = reportedSubscribed
        Task { [api] in
            await SubscriptionStateStore.shared.toggle(channelId: channelId, reported: reported, api: api)
        }
    }

    /// `/next`'s answer, only while it belongs to the playing video.
    private var reportedSubscribed: Bool? {
        guard let reportedSubscription, reportedSubscription.videoId == currentVideo?.id else { return nil }
        return reportedSubscription.subscribed
    }
}
