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
