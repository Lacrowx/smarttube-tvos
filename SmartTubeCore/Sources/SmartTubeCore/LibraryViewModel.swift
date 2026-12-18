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
//
// Every load gets a generation: the answer of a load or page that a newer load replaced is
// dropped, and only the newest load ends `isLoading`.

@MainActor
@Observable
public final class LibraryViewModel {

    public enum Section: String, CaseIterable, Sendable {
        case subscriptions, history, playlists, channels
    }

    public private(set) var section: Section
    /// The section's videos (Subscriptions, History, Playlists as placeholder videos).
    public private(set) var videos: [Video] = []
    /// The Channels section's channels.
    public private(set) var channels: [Channel] = []
    public private(set) var isLoading = false
    /// When the section last finished loading; nil while it loads or before.
    public private(set) var loadedAt: Date?
    public var error: Error?
    /// Loading, or not loaded yet (the first load starts when the tab shows): a spinner, not
    /// the empty state.
    public var isAwaitingContent: Bool { isLoading || (loadedAt == nil && error == nil) }
    /// What Settings leave out (`FeedFilter`): `displayedVideos` doesn't show it.
    public var filter = FeedFilter()

    /// `videos` as the section shows them.
    public var displayedVideos: [Video] { filter.apply(videos) }

    private let api: any InnerTubeAPIProtocol
    private let localHistory: LocalWatchHistoryStore
    private let localSubscriptions: LocalSubscriptionStore
    private let subscriptionState: SubscriptionStateStore
    private var nextPageToken: String?
    private var hasAuthToken = false
    /// Settings › History off: the History section shows nothing.
    private var historyEnabled = true
    private var generation = 0
    private(set) var loadTask: Task<Void, Never>?  // internal for tests
    private var pageTask: Task<Void, Never>?
    private var enrichTask: Task<Void, Never>?
    private var observerTasks: [Task<Void, Never>] = []

    private static let fetchTimeout: Duration = .seconds(20)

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
        generation += 1
        loadTask?.cancel()
        pageTask?.cancel()
        pageTask = nil
        enrichTask?.cancel()
        videos = []
        channels = []
        nextPageToken = nil
        loadedAt = nil
        error = nil
        isLoading = true
        let generation = generation
        let section = section
        loadTask = Task { await load(section, generation: generation) }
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
        guard nextPageToken != nil, pageTask == nil, !isLoading else { return }
        let generation = generation
        let section = section
        isLoading = true
        pageTask = Task {
            await fetchNextPages(section, generation: generation)
            guard generation == self.generation else { return }
            pageTask = nil
            isLoading = false
        }
    }

    // MARK: - Fetching

    private struct Content {
        var videos: [Video] = []
        var nextPageToken: String?
        var channels: [Channel] = []
    }

    private func load(_ section: Section, generation: Int) async {
        defer { if generation == self.generation { isLoading = false } }
        do {
            let content = try await withTimeout { try await self.fetch(section) }
            guard generation == self.generation, !Task.isCancelled else { return }
            videos = content.videos
            nextPageToken = content.nextPageToken
            channels = content.channels
            loadedAt = Date()
            if section == .channels, hasAuthToken {
                subscriptionState.updateList(channelIds: channels.map(\.id))
                enrichTask = Task { await enrichChannelAvatars(generation: generation) }
            }
            // A first page the filter hides entirely shows no card to ask for more.
            if displayedVideos.isEmpty, nextPageToken != nil {
                await fetchNextPages(section, generation: generation)
            }
        } catch {
            guard generation == self.generation, !Task.isCancelled else { return }
            libraryLog.error("\(section.rawValue) failed: \(String(describing: error))")
            self.error = error
        }
    }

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

    private func fetch(_ section: Section) async throws -> Content {
        switch section {
        case .subscriptions:
            if hasAuthToken {
                let group = try await api.fetchSubscriptions(continuationToken: nil)
                return Content(videos: Self.newestFirst(group.videos), nextPageToken: group.nextPageToken)
            }
            let local = await LocalSubscriptionFeedService.shared.fetchFeed(store: localSubscriptions, api: api)
            return Content(videos: Self.newestFirst(local))
        case .history:
            guard historyEnabled else { return Content() }
            // #150: YouTube doesn't reliably credit watches to the account for device-code
            // sign-in, so this device's history comes first, then the account's. Without the
            // account's, this device's still shows; with neither, the section failed to load.
            let local = localHistory.videos
            do {
                let remote = try await api.fetchHistory(continuationToken: nil)
                var videos = local
                videos.appendNew(remote.videos)
                return Content(videos: videos, nextPageToken: remote.nextPageToken)
            } catch {
                guard !local.isEmpty else { throw error }
                libraryLog.error("account history failed: \(String(describing: error))")
                return Content(videos: local)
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
            return Content(videos: videos)
        case .channels:
            if hasAuthToken {
                return Content(channels: try await api.fetchSubscribedChannels())
            }
            let local = await localSubscriptions.allChannelsSortedBySubscriptionDate()
            return Content(channels: local.map { $0.toChannel() })
        }
    }

    /// The first page sorted newest first, without repeats. Later pages are appended as they
    /// come: sorting them in would move cards that already show.
    private static func newestFirst(_ videos: [Video]) -> [Video] {
        var unique: [Video] = []
        unique.appendNew(videos)
        return unique.sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
    }

    /// Fetches the next page, and the one after while a page adds no shown video (no card
    /// would appear to ask for more).
    private func fetchNextPages(_ section: Section, generation: Int) async {
        var hiddenPages = 0
        while let token = nextPageToken, !Task.isCancelled {
            do {
                let group = try await retryWithBackoff(label: "LibraryVM[\(section.rawValue)]") {
                    switch section {
                    case .history: return try await self.api.fetchHistory(continuationToken: token)
                    default: return try await self.api.fetchSubscriptions(continuationToken: token)
                    }
                }
                guard generation == self.generation, !Task.isCancelled else { return }
                let shownBefore = displayedVideos.count
                videos.appendNew(group.videos)
                nextPageToken = group.nextPageToken
                guard displayedVideos.count == shownBefore else { return }
                hiddenPages += 1
                if hiddenPages >= VideoPaging.maxHiddenPagesInARow { return }
            } catch {
                guard generation == self.generation, !Task.isCancelled else { return }
                libraryLog.error("\(section.rawValue) page failed: \(String(describing: error))")
                self.error = error
                return
            }
        }
    }

    // MARK: - Channel avatars

    /// The subscription list has no avatars: each channel's About tab gives one. Requests run
    /// at once; avatars are filled in as they arrive.
    private func enrichChannelAvatars(generation: Int) async {
        let missing = channels.filter { $0.thumbnailURL == nil }.map(\.id)
        guard !missing.isEmpty else { return }
        let api = self.api
        await withTaskGroup(of: (String, URL?).self) { group in
            for channelId in missing {
                group.addTask { (channelId, try? await api.fetchChannelThumbnailURL(channelId: channelId)) }
            }
            for await (channelId, url) in group {
                guard generation == self.generation, !Task.isCancelled else { return }
                guard let url, let index = channels.firstIndex(where: { $0.id == channelId }) else { continue }
                channels[index].thumbnailURL = url
            }
        }
    }

    // MARK: - Changes made elsewhere in the app

    private func observeChanges() {
        observerTasks.append(
            observeNotifications(named: .hideVideoFromFeed, for: self) { owner, note in
                guard let videoId = note.userInfo?["videoId"] as? String else { return }
                owner.videos.removeAll { $0.id == videoId }
            })
        observerTasks.append(
            observeNotifications(named: .hideChannelFromFeed, for: self) { owner, note in
                guard let channelId = note.userInfo?["channelId"] as? String else { return }
                owner.videos.removeAll { $0.channelId == channelId }
            })
        observerTasks.append(
            observeNotifications(named: .accountDidChange, for: self) { owner, note in
                owner.reloadForAccountChange(signedIn: note.userInfo?["signedIn"] as? Bool ?? false)
            })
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
                channels.removeAll { $0.id == channelId }
            } else if var channel, !channels.contains(where: { $0.id == channelId }) {
                channel.isSubscribed = true
                channels.insert(channel, at: 0)
            }
        case .subscriptions where !subscribed:
            videos.removeAll { $0.channelId == channelId }
        default:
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
        channels.removeAll { $0.id == channelId }
        videos.removeAll { $0.channelId == channelId }
    }
}
