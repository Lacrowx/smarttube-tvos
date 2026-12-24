import Foundation
import Observation

private let liveLog = ViewModelLogger(category: "Live")

// MARK: - LiveViewModel
//
// The Live page: what the account's subscriptions stream now, then the shelves of YouTube's Live channel.

@MainActor
@Observable
public final class LiveViewModel {

    /// The rows that have something to show. A stream is only in the first row that has it.
    public var displayedShelves: [LiveShelf] {
        var seen = Set<String>()
        return shelves.compactMap { shelf in
            let filter = shelf.kind == .subscriptions ? filter.forOwnChoice : filter
            let videos = filter.apply(shelf.videos).filter { seen.insert($0.id).inserted }
            return videos.isEmpty ? nil : LiveShelf(kind: shelf.kind, videos: videos)
        }
    }
    /// Loading, or not loaded yet: a spinner, not the empty state.
    public var isAwaitingContent: Bool { isLoading || (loadedAt == nil && error == nil) }
    public private(set) var error: Error?
    /// What Settings leave out (`FeedFilter`): `displayedShelves` doesn't show it.
    public var filter = FeedFilter()
    /// Whose streams YouTube's rows show (`LiveRegion.code`). Another region loads at once, without the
    /// old one's rows.
    public var region: String {
        didSet {
            guard region != oldValue else { return }
            shelves.removeAll { $0.kind != .subscriptions }
            load()
        }
    }

    private let api: any InnerTubeAPIProtocol
    private var shelves: [LiveShelf] = []
    private var isLoading = false
    private var loadedAt: Date?
    private var hasAuthToken = false
    private(set) var loadTask: Task<Void, Never>?  // internal for tests
    private var observerTasks: [Task<Void, Never>] = []

    public init(api: any InnerTubeAPIProtocol, region: String) {
        self.api = api
        self.region = region
        observerTasks = observeFeedHides(for: self) { owner, isHidden in
            for index in owner.shelves.indices { owner.shelves[index].videos.removeAll(where: isHidden) }
        }
        observerTasks.append(
            observeAccountChanges(for: self) { owner, signedIn in
                owner.hasAuthToken = signedIn
                owner.shelves = []
                owner.load()
            })
    }

    /// The first load, and another one after signing in or out. A refreshed token changes nothing.
    public func updateAuthToken(_ token: String?) async {
        let wasSignedIn = hasAuthToken
        hasAuthToken = token != nil
        await api.setAuthToken(token)
        if hasAuthToken != wasSignedIn || (loadedAt == nil && !isLoading) { load() }
    }

    /// Loads again after `threshold` (streams end), or when the last load failed.
    public func refreshIfStale(threshold: TimeInterval = 5 * 60) {
        guard !isLoading else { return }
        if error != nil || loadedAt.map({ Date().timeIntervalSince($0) > threshold }) == true { load() }
    }

    /// The rows stay on screen until the new ones are there.
    public func load() {
        loadTask?.cancel()
        isLoading = true
        let (api, region, signedIn) = (api, region, hasAuthToken)
        loadTask = Task {
            async let subscriptions = signedIn ? Self.subscriptions(api) : []
            var loaded: [LiveShelf] = []
            var failure: Error?
            do { loaded = try await api.fetchLive(region: region) } catch { failure = error }
            let streams = await subscriptions
            guard !Task.isCancelled else { return }
            if let failure {
                liveLog.error("live failed: \(String(describing: failure))")
            } else {
                loadedAt = Date()
            }
            if failure == nil || shelves.isEmpty {
                shelves = [LiveShelf(kind: .subscriptions, videos: streams)] + loaded
            }
            error = failure
            isLoading = false
        }
    }

    /// YouTube has no list of the subscriptions that are live: their streams are in the feed's first page.
    nonisolated private static func subscriptions(_ api: any InnerTubeAPIProtocol) async -> [Video] {
        do {
            return try await api.fetchSubscriptions().videos.filter(\.isLive)
        } catch {
            liveLog.error("subscriptions failed: \(String(describing: error))")
            return []
        }
    }
}
