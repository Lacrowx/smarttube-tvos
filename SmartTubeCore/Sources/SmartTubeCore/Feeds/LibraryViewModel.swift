import Foundation
import Observation
import os

private let libraryLog = ViewModelLogger(category: "Library")

// MARK: - LibraryError

public enum LibraryError: LocalizedError {
    case timeout

    public var errorDescription: String? {
        switch self {
        case .timeout:
            return String(localized: "The feed took too long to load. Check your connection and try again.")
        }
    }
}

// MARK: - LibraryViewModel
//
// The Library tab: the account's (or, signed out, the followed channels') Subscriptions feed,
// the watch history, the playlists and the subscribed channels. One section shows at a time.

@MainActor
@Observable
public final class LibraryViewModel {

    public enum Section: String, CaseIterable, Sendable {
        case subscriptions, history, playlists, channels
    }

    public private(set) var section: Section
    /// The section's videos (Subscriptions, History, Playlists as placeholder videos).
    public var videos: [Video] { list.videos }
    /// `videos` as the section shows them.
    public var displayedVideos: [Video] { list.displayedVideos }
    /// The Channels section's channels.
    public var channels: [Channel] { list.channels }
    public var isLoading: Bool { list.loading != nil }
    /// When the section last finished loading; nil while it loads or before.
    public var loadedAt: Date? { list.loadedAt }
    public var error: Error? {
        get { list.error }
        set { list.error = newValue }
    }
    /// Loading, or not loaded yet (the first load starts when the tab shows): a spinner, not
    /// the empty state.
    public var isAwaitingContent: Bool { list.isAwaitingContent }
    /// What Settings leave out (`FeedFilter`): `displayedVideos` doesn't show it.
    public var filter: FeedFilter {
        get { list.filter }
        set { list.filter = newValue }
    }

    private let api: any InnerTubeAPIProtocol
    private let localHistory: LocalWatchHistoryStore
    private let localSubscriptions: LocalSubscriptionStore
    private let subscriptionState: SubscriptionStateStore
    private let list = PagedList(name: "Library")
    private var hasAuthToken = false
    /// Settings › History off: the History section shows nothing.
    private var historyEnabled = true
    var loadTask: Task<Void, Never>? { list.task }  // internal for tests
    private var enrichTask: Task<Void, Never>?
    private var observerTasks: [Task<Void, Never>] = []

    private static let fetchTimeout: Duration = .seconds(20)
    private static let avatarRequestsAtOnce = 6

    public init(
        api: any InnerTubeAPIProtocol, section: Section = .subscriptions,
        localHistory: LocalWatchHistoryStore = .shared,
        localSubscriptions: LocalSubscriptionStore = .shared,
        subscriptionState: SubscriptionStateStore = .shared
    ) {
        self.api = api
        self.section = section
        self.localHistory = localHistory
        self.localSubscriptions = localSubscriptions
        self.subscriptionState = subscriptionState
        observeChanges()
    }

    // MARK: - Sections and loading

    /// Shows `section`, loading it afresh. Selecting the section already shown does nothing.
    public func select(_ section: Section) {
        guard section != self.section else { return }
        self.section = section
        reload()
    }

    /// The first load, unless one ran or runs already.
    public func loadIfNeeded() {
        guard loadedAt == nil, !isLoading else { return }
        reload()
    }

    /// Loads the section afresh; whatever an earlier load or page still fetches is dropped.
    public func reload() {
        let section = section
        list.load { [weak self] token in
            guard let self else { throw CancellationError() }
            guard let token else { return try await withTimeout { try await self.firstPage(of: section) } }
            return try await nextPage(of: section, token: token)
        }
        enrichTask?.cancel()
        guard section == .channels, hasAuthToken else { return }
        let load = list.task
        enrichTask = Task {
            await load?.value
            guard !Task.isCancelled, loadedAt != nil else { return }
            await enrichChannelAvatars()
        }
    }

    /// Signs in or out. Signing in reloads; signing out reloads the sections whose content
    /// depends on the account. A refreshed token for the same sign-in changes nothing.
    public func updateAuthToken(_ token: String?) async {
        let wasSignedIn = hasAuthToken
        hasAuthToken = token != nil
        await api.setAuthToken(token)
        if hasAuthToken, !wasSignedIn {
            reload()
        } else if wasSignedIn, !hasAuthToken, section == .subscriptions || section == .channels {
            reload()
        }
    }

    /// Settings › History. Reloads History when it shows.
    public func updateHistoryEnabled(_ enabled: Bool) {
        guard historyEnabled != enabled else { return }
        historyEnabled = enabled
        if section == .history { reload() }
    }

    /// Called as the end of the list nears: fetches the next page, if there is one.
    public func loadMore() {
        list.loadNextPage()
    }

    // MARK: - Fetching

    private func withTimeout<T: Sendable>(_ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: Self.fetchTimeout)
                throw LibraryError.timeout
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw LibraryError.timeout }
            return first
        }
    }

    private func firstPage(of section: Section) async throws -> VideoGroup {
        switch section {
        case .subscriptions:
            if hasAuthToken {
                let group = try await api.fetchSubscriptions(continuationToken: nil)
                // YouTube's Shorts shelf has no dates, so it can't be sorted in. Home shows it.
                let videos = group.videos.filter { !$0.isShort || $0.publishedAt != nil }
                return VideoGroup(videos: Self.newestFirst(videos), nextPageToken: group.nextPageToken)
            }
            let local = await LocalSubscriptionFeedService.shared.fetchFeed(store: localSubscriptions, api: api)
            return VideoGroup(videos: Self.newestFirst(local))
        case .history:
            guard historyEnabled else { return VideoGroup() }
            // #150: YouTube doesn't reliably credit watches to the account for device-code
            // sign-in, so this device's history comes first, then the account's. Without the
            // account's, this device's still shows; with neither, the section failed to load.
            let local = localHistory.videos
            do {
                let remote = try await api.fetchHistory(continuationToken: nil)
                var videos = local
                videos.appendNew(remote.videos)
                return VideoGroup(videos: videos, nextPageToken: remote.nextPageToken)
            } catch {
                guard !local.isEmpty else { throw error }
                libraryLog.error("account history failed: \(String(describing: error))")
                return VideoGroup(videos: local)
            }
        case .playlists:
            let playlists = try await api.fetchUserPlaylists()
            // Shown as cards: placeholder videos whose ID is the playlist's.
            let videos = playlists.map { playlist in
                Video(
                    id: playlist.id, title: playlist.title,
                    channelTitle: playlist.videoCount.map { "\($0) videos" } ?? "",
                    thumbnailURL: playlist.thumbnailURL, playlistId: playlist.id)
            }
            return VideoGroup(videos: videos)
        case .channels:
            if hasAuthToken {
                let channels = try await api.fetchSubscribedChannels()
                try Task.checkCancellation()
                subscriptionState.updateList(channelIds: channels.map(\.id))
                return Self.page(of: channels)
            }
            let local = await localSubscriptions.allChannelsSortedBySubscriptionDate()
            return Self.page(of: local.map { $0.toChannel() })
        }
    }

    /// The first page sorted newest first, without repeats. Later pages are appended as they
    /// come: sorting them in would move cards that already show.
    private static func newestFirst(_ videos: [Video]) -> [Video] {
        var unique: [Video] = []
        unique.appendNew(videos)
        return unique.sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
    }

    private static func page(of channels: [Channel]) -> VideoGroup {
        var page = VideoGroup()
        page.channels = channels
        return page
    }

    private func nextPage(of section: Section, token: String) async throws -> VideoGroup {
        try await retryWithBackoff(label: "LibraryVM[\(section.rawValue)]") {
            switch section {
            case .history: try await api.fetchHistory(continuationToken: token)
            default: try await api.fetchSubscriptions(continuationToken: token)
            }
        }
    }

    // MARK: - Channel avatars

    /// The subscription list has no avatars: each channel's About tab gives one. A few requests run
    /// at once, not one for each of hundreds of channels; avatars are filled in as they arrive.
    private func enrichChannelAvatars() async {
        var missing = channels.filter { $0.thumbnailURL == nil }.map(\.id)[...]
        let api = self.api
        await withTaskGroup(of: (String, URL?).self) { group in
            func requestNext() {
                guard let channelId = missing.popFirst() else { return }
                group.addTask { (channelId, try? await api.fetchChannelThumbnailURL(channelId: channelId)) }
            }
            for _ in 0..<Self.avatarRequestsAtOnce { requestNext() }
            for await (channelId, url) in group {
                guard !Task.isCancelled else { return }
                requestNext()
                guard let url, let index = channels.firstIndex(where: { $0.id == channelId }) else { continue }
                list.channels[index].thumbnailURL = url
            }
        }
    }

    // MARK: - Changes made elsewhere in the app

    private func observeChanges() {
        observerTasks.append(
            observeAccountChanges(for: self) { owner, signedIn in owner.reloadForAccountChange(signedIn: signedIn) })
        observerTasks.append(
            observeNotifications(named: .subscriptionsDidChange, for: self) { owner, note in
                guard let channelId = note.userInfo?["channelId"] as? String else { return }
                owner.applySubscriptionChange(
                    channelId: channelId, subscribed: note.userInfo?["subscribed"] as? Bool ?? false,
                    channel: note.userInfo?["channel"] as? Channel)
            })
        observerTasks.append(
            observeNotifications(named: .localSubscriptionsDidChange, for: self) { owner, note in
                guard note.object as? LocalSubscriptionStore === owner.localSubscriptions,
                    let channelId = note.userInfo?["channelId"] as? String
                else { return }
                owner.applyLocalSubscriptionChange(
                    channelId: channelId, followed: note.userInfo?["followed"] as? Bool ?? false)
            })
        observerTasks.append(
            observeNotifications(named: .localWatchHistoryDidClear, for: self) { owner, note in
                guard owner.section == .history, note.object as? LocalWatchHistoryStore === owner.localHistory
                else { return }
                owner.reload()
            })
    }

    /// Another account, or none. It changes in Settings, where Library doesn't see the token
    /// change, and a new token alone looks like a refresh.
    func reloadForAccountChange(signedIn: Bool) {
        hasAuthToken = signedIn
        reload()
    }

    /// Keeps the open Channels or Subscriptions section in step with a subscribe or
    /// unsubscribe made in this app. The other sections pick it up on their next load.
    func applySubscriptionChange(channelId: String, subscribed: Bool, channel: Channel?) {
        guard hasAuthToken else { return }
        switch section {
        case .channels:
            if !subscribed {
                list.channels.removeAll { $0.id == channelId }
            } else if var channel, !channels.contains(where: { $0.id == channelId }) {
                channel.isSubscribed = true
                list.channels.insert(channel, at: 0)
            }
        case .subscriptions:
            if subscribed {
                reload()
            } else {
                list.removeVideos { $0.channelId == channelId }
            }
        case .history, .playlists:
            break
        }
    }

    /// The same for a channel followed or unfollowed on this device, signed out: an unfollowed
    /// one leaves in place, a followed one needs its videos fetched.
    private func applyLocalSubscriptionChange(channelId: String, followed: Bool) {
        guard !hasAuthToken, section == .channels || section == .subscriptions else { return }
        // The list being loaded may have been read before the change.
        guard !followed, !isLoading else {
            reload()
            return
        }
        list.channels.removeAll { $0.id == channelId }
        list.removeVideos { $0.channelId == channelId }
    }
}
