import Foundation

// MARK: - Feed feedback notification names
//
// Posted by VideoCardView when the user selects a feed feedback action
// (Not Interested, Don't Like, Don't Recommend Channel).
// Defined here in SmartTubeCore so ViewModels can observe without
// importing the SmartTubeTV UI module.

public extension Notification.Name {
    /// Posted when a specific video should be removed from the current feed.
    /// userInfo key: "videoId" (String)
    static let hideVideoFromFeed = Notification.Name("com.smarttube.hideVideoFromFeed")
    /// Posted when all videos from a channel should be removed from the current feed.
    /// userInfo key: "channelId" (String)
    static let hideChannelFromFeed = Notification.Name("com.smarttube.hideChannelFromFeed")
    /// Posted by WatchLaterMembershipStore when this app adds or removes a Watch Later video,
    /// so an open Watch Later list updates without a refresh (#157).
    /// userInfo keys: "videoId" (String), "added" (Bool)
    static let watchLaterDidChange = Notification.Name("com.smarttube.watchLaterDidChange")
    /// Posted by PlaylistActions after a video was moved out of a playlist other than Watch Later, so
    /// that playlist's open page drops it.
    /// userInfo keys: "playlistId" (String), "entryToken" (String)
    static let playlistEntryDidLeave = Notification.Name("com.smarttube.playlistEntryDidLeave")
    /// Posted by AuthService when the user switches to another channel (Brand Account), so the
    /// app goes back to Home. Feeds reload on `accountDidChange`, which follows it.
    static let activeChannelDidChange = Notification.Name("com.smarttube.activeChannelDidChange")
    /// Posted once the shared InnerTubeAPI uses another account: after a sign-in, a sign-out or a
    /// Brand Account switch. Signed-in feeds reload under it, also those not on screen.
    /// userInfo key: "signedIn" (Bool)
    static let accountDidChange = Notification.Name("com.smarttube.accountDidChange")
    /// Posted by SubscriptionStateStore after this app subscribed to or unsubscribed from a
    /// channel, so feeds and channel lists drop or pick up that channel without waiting.
    /// userInfo keys: "channelId" (String), "subscribed" (Bool), "channel" (Channel, optional)
    static let subscriptionsDidChange = Notification.Name("com.smarttube.subscriptionsDidChange")
    /// Posted by LocalWatchHistoryStore (the object) after this device's history was cleared.
    static let localWatchHistoryDidClear = Notification.Name("com.smarttube.localWatchHistoryDidClear")
    /// Posted by VideoStateStore (the object) after the position in a video was saved.
    static let watchPositionDidSave = Notification.Name("com.smarttube.watchPositionDidSave")
    /// Posted by LocalSubscriptionStore (the object) after a channel was followed or unfollowed on this device
    /// (signed out). userInfo keys: "channelId" (String), "followed" (Bool)
    static let localSubscriptionsDidChange = Notification.Name("com.smarttube.localSubscriptionsDidChange")
}
