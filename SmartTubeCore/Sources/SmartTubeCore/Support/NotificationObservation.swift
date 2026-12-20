import Foundation

/// Runs `handle` on the main actor for every `name` notification on the default center
/// while `owner` lives. The loop ends with the first notification after `owner` is gone,
/// so a released view model leaves no endless observer task behind.
@MainActor
public func observeNotifications<Owner: AnyObject & Sendable>(
    named name: Notification.Name,
    for owner: Owner,
    _ handle: @escaping @MainActor (Owner, Notification) -> Void
) -> Task<Void, Never> {
    Task { [weak owner] in
        for await note in NotificationCenter.default.notifications(named: name) {
            guard let owner else { return }
            handle(owner, note)
        }
    }
}

/// "Not Interested" and "Don't Recommend Channel": calls `remove` with what tells the videos that
/// leave every open feed.
@MainActor
func observeFeedHides<Owner: AnyObject & Sendable>(
    for owner: Owner, _ remove: @escaping @MainActor (Owner, _ isHidden: (Video) -> Bool) -> Void
) -> [Task<Void, Never>] {
    [
        observeNotifications(named: .hideVideoFromFeed, for: owner) { owner, note in
            guard let videoId = note.userInfo?["videoId"] as? String else { return }
            remove(owner) { $0.id == videoId }
        },
        observeNotifications(named: .hideChannelFromFeed, for: owner) { owner, note in
            guard let channelId = note.userInfo?["channelId"] as? String else { return }
            remove(owner) { $0.channelId == channelId }
        },
    ]
}

/// Another account, or none: calls `reload` with whether one is signed in now.
@MainActor
func observeAccountChanges<Owner: AnyObject & Sendable>(
    for owner: Owner, _ reload: @escaping @MainActor (Owner, _ signedIn: Bool) -> Void
) -> Task<Void, Never> {
    observeNotifications(named: .accountDidChange, for: owner) { owner, note in
        reload(owner, note.userInfo?["signedIn"] as? Bool ?? false)
    }
}
