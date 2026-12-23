import Foundation
import Network
import os

private let cacheLog = Logger(subsystem: appSubsystem, category: "PreloadCache")

// MARK: - PrefetchPriority

/// Priority tiers for the prefetch queue.
/// Higher raw values are dispatched first.
public enum PrefetchPriority: Int, Comparable, CaseIterable, Sendable {
    case speculative = 0  // likely next video: autoplay's next, upcoming Shorts
    case immediate = 1  // the next queue video

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

// MARK: - PrefetchRequest

struct PrefetchRequest: Sendable {
    let videoId: String
    let sponsorCategories: Set<SponsorSegment.Category>
    let authToken: String?
    let deArrowEnabled: Bool
    let priority: PrefetchPriority
    let enqueuedAt: Date
}

// MARK: - Prefetching

extension VideoPreloadCache {

    /// Enqueues a background prefetch for all data types for `videoId`.
    /// Requests are sorted by `priority`; the queue is bounded at `maxQueueDepth`
    /// and evicts the lowest-priority item on overflow (enqueue-not-drop pattern).
    /// `authToken` only says whether the user is signed in (see `prefetchedTrackingURLs`);
    /// requests are signed in by the API passed to `configure(api:)`.
    public func prefetch(
        videoId: String,
        sponsorCategories: Set<SponsorSegment.Category>,
        authToken: String?,
        deArrowEnabled: Bool,
        priority: PrefetchPriority
    ) {
        // Playlist IDs are not video IDs — skip them to avoid wasted /player calls.
        let isPlaylistId =
            videoId == PlaylistInfo.watchLaterID || videoId == PlaylistInfo.likedVideosID || videoId.hasPrefix("PL")
        if isPlaylistId { return }
        // Skip while YouTube is blocking the network, and videos that failed recently.
        guard gate.allows(videoId: videoId, now: .init()) else { return }
        if let entry = playerInfoCache[videoId], !entry.isExpired { return }
        if prefetchTasks[videoId] != nil { return }
        // If already queued, upgrade priority if higher and re-sort
        if let idx = prefetchQueue.firstIndex(where: { $0.videoId == videoId }) {
            if priority > prefetchQueue[idx].priority {
                prefetchQueue[idx] = PrefetchRequest(
                    videoId: videoId,
                    sponsorCategories: sponsorCategories,
                    authToken: authToken,
                    deArrowEnabled: deArrowEnabled,
                    priority: priority,
                    enqueuedAt: prefetchQueue[idx].enqueuedAt
                )
                prefetchQueue.sort { $0.priority > $1.priority }
            }
            return
        }
        if prefetchQueue.count >= Self.maxQueueDepth {
            prefetchQueue.removeLast()
        }
        let request = PrefetchRequest(
            videoId: videoId,
            sponsorCategories: sponsorCategories,
            authToken: authToken,
            deArrowEnabled: deArrowEnabled,
            priority: priority,
            enqueuedAt: .init()
        )
        let insertIdx = prefetchQueue.firstIndex(where: { $0.priority < priority }) ?? prefetchQueue.endIndex
        prefetchQueue.insert(request, at: insertIdx)
        let qDepth = prefetchQueue.count
        let wCount = activeWorkerCount
        cacheLog.notice(
            "[prefetch] ENQUEUE \(videoId, privacy: .public) priority=\(priority.rawValue, privacy: .public) queueDepth=\(qDepth, privacy: .public) workers=\(wCount, privacy: .public)"
        )
        drainQueue()
    }

    /// `true` while prefetching is paused because YouTube blocked this network.
    public var isPausedForNetworkBlock: Bool { gate.isPaused(now: .init()) }

    /// Stops background prefetching for `PrefetchGate.networkBlockPause` and drops the
    /// queue. Call when YouTube answers a `/player` request with `APIError.ipBlocked`.
    public func pauseForNetworkBlock() {
        gate.noteNetworkBlock(now: .init())
        prefetchQueue.removeAll()
        cacheLog.notice("[prefetch] PAUSED — YouTube is blocking this network; queue dropped")
    }

    /// Ends the pause. Call when YouTube answers a `/player` request without a sign-in.
    public func resumeAfterNetworkBlock() {
        guard isPausedForNetworkBlock else { return }
        gate.noteNetworkServed()
        cacheLog.notice("[prefetch] RESUMED — YouTube answers this network, or it is another one")
    }

    // MARK: - Private: worker pool drain

    func updatePath(_ path: NWPath) {
        // The first path is the one the app started on.
        if currentPath != nil, path.status == .satisfied { resumeAfterNetworkBlock() }
        currentPath = path
        drainQueue()
    }

    /// Maximum concurrent prefetch workers for the current network path.
    /// Returns 0 when offline — new prefetches are paused but in-flight tasks continue.
    var networkCap: Int {  // internal for tests
        guard let path = currentPath, path.status == .satisfied else {
            // No path yet or path unsatisfied — allow WiFi workers until first update.
            return currentPath == nil ? Self.maxWorkersWiFi : 0
        }
        if path.isConstrained || path.isExpensive {
            return Self.maxWorkersCellular
        }
        return Self.maxWorkersWiFi
    }

    /// Data types allowed for prefetch on the current network path.
    /// Cellular/expensive paths skip large cosmetic fetches (deArrow). End cards are never
    /// prefetched: they need a second `/player` request (Web client) per card, and are only
    /// shown at the end of a video, so the live load fetches them when the video plays.
    var allowedPrefetchDataTypes: Set<String> {  // internal for tests
        guard let path = currentPath, path.status == .satisfied else {
            return currentPath == nil
                ? ["playerInfo", "nextInfo", "sponsorSegments", "deArrowBranding"] : []
        }
        if path.isConstrained || path.isExpensive {
            return ["playerInfo", "nextInfo", "sponsorSegments"]
        }
        return ["playerInfo", "nextInfo", "sponsorSegments", "deArrowBranding"]
    }

    /// `allowedPrefetchDataTypes` without the DeArrow lookup when DeArrow is off.
    func prefetchDataTypes(deArrowEnabled: Bool) -> Set<String> {  // internal for tests
        deArrowEnabled ? allowedPrefetchDataTypes : allowedPrefetchDataTypes.subtracting(["deArrowBranding"])
    }

    /// Starts worker tasks up to the current cap until the queue is empty.
    /// Called by `prefetch()` and by each worker on completion.
    func drainQueue(workerCap: Int? = nil) {
        let cap = workerCap ?? networkCap
        guard cap > 0 else { return }  // paused when offline
        guard !gate.isPaused(now: .init()) else { return }
        while activeWorkerCount < cap, !prefetchQueue.isEmpty {
            let request = prefetchQueue.removeFirst()
            guard prefetchTasks[request.videoId] == nil else { continue }
            activeWorkerCount += 1
            let task = Task(priority: .background) {
                await self.runPrefetch(
                    videoId: request.videoId,
                    sponsorCategories: request.sponsorCategories,
                    authToken: request.authToken,
                    deArrowEnabled: request.deArrowEnabled
                )
                self.activeWorkerCount = max(0, self.activeWorkerCount - 1)
                self.drainQueue()
            }
            prefetchTasks[request.videoId] = task
        }
    }

    // MARK: - Public: in-flight coalescing

    /// Returns a shared Task that resolves to the player info for `videoId`.
    /// If a fetch is already in-flight (from a concurrent prefetch or live load),
    /// the existing Task is returned — no duplicate network request is made.
    public func getOrFetchPlayerInfo(videoId: String) -> Task<PlayerInfo?, Never> {
        if let existing = inFlightPlayerFetches[videoId] {
            cacheLog.notice("[coalesce] returning existing in-flight task for \(videoId, privacy: .public)")
            return existing
        }
        cacheLog.notice("[coalesce] creating new in-flight task for \(videoId, privacy: .public)")
        let generation = authGeneration
        let task = Task<PlayerInfo?, Never>(priority: .userInitiated) {
            let result: PlayerInfo?
            do {
                result = try await self.fetchPlayerInfo(videoId: videoId)
            } catch APIError.ipBlocked {
                self.pauseForNetworkBlock()
                result = nil
            } catch {
                result = nil
            }
            if generation == self.authGeneration { self.inFlightPlayerFetches.removeValue(forKey: videoId) }
            return result
        }
        inFlightPlayerFetches[videoId] = task
        return task
    }

    /// The answer the player asks for first; the regular one for a video without its `sabr` stream.
    private func fetchPlayerInfo(videoId: String) async throws -> PlayerInfo {
        do {
            let info = try await api.fetchSABRInfo(videoId: videoId, client: .iOSGoogleApp)
            if info.sabr != nil { return info }
        } catch APIError.ipBlocked(let reason) {
            throw APIError.ipBlocked(reason)
        } catch {
            cacheLog.notice("[prefetch] no SABR stream for \(videoId, privacy: .public)")
        }
        return try await api.fetchPlayerInfo(videoId: videoId, client: .iOS)
    }

    /// The running prefetch for `videoId`, so tests can wait for it.
    func prefetchTask(for videoId: String) -> Task<Void, Never>? { prefetchTasks[videoId] }

    /// Returns the in-flight player fetch task for `videoId`, or `nil` if none is running.
    /// Used by `loadAsync` to coalesce with a concurrent prefetch without losing error context.
    public func inFlightPlayerFetch(videoId: String) -> Task<PlayerInfo?, Never>? {
        inFlightPlayerFetches[videoId]
    }

    // MARK: - Private: prefetch implementation

    /// The tracking URLs a prefetch caches. Signed in, none: the player response here is signed
    /// out, and YouTube credits watch-history pings only with the params of a signed-in
    /// response, which the player fetches itself when it loads the video (a cached `nil` counts
    /// as a miss there). Signed out, the player response's own URLs.
    static func prefetchedTrackingURLs(from player: PlayerInfo?, signedIn: Bool) -> PlaybackTrackingURLs? {
        signedIn ? nil : player?.trackingURLs
    }

    private func runPrefetch(
        videoId: String,
        sponsorCategories: Set<SponsorSegment.Category>,
        authToken: String?,
        deArrowEnabled: Bool
    ) async {
        guard !Task.isCancelled else { return }
        let generation = authGeneration
        let startedAt = Date()
        let allowed = prefetchDataTypes(deArrowEnabled: deArrowEnabled)
        cacheLog.notice(
            "[prefetch] START \(videoId, privacy: .public) allowed=\(allowed.sorted().joined(separator: ","), privacy: .public)"
        )

        // Route through getOrFetchPlayerInfo so a concurrent live-load for the
        // same video reuses this in-flight task instead of issuing a second request.
        let playerFetchTask = getOrFetchPlayerInfo(videoId: videoId)
        // Gate optional fetches on the current network path.
        async let nextResult = allowed.contains("nextInfo") ? (try? await api.fetchNextInfo(videoId: videoId)) : nil
        async let sponsorResult = sponsorBlock.fetchSegments(videoId: videoId, categories: sponsorCategories)
        async let deArrowResult =
            allowed.contains("deArrowBranding") ? await deArrow.branding(for: videoId) : nil

        // Tracking URLs: see `prefetchedTrackingURLs(from:signedIn:)`.
        let (next, sponsor, dearrow) = await (nextResult, sponsorResult, deArrowResult)
        let player = await playerFetchTask.value

        guard !Task.isCancelled, generation == authGeneration else { return }

        let elapsed = String(format: "%.2fs", Date().timeIntervalSince(startedAt))

        if let player {
            store(playerInfo: player, for: videoId)
            gate.noteSuccess(videoId: videoId)
        } else {
            gate.noteFailure(videoId: videoId, now: .init())
        }
        let tracking = Self.prefetchedTrackingURLs(from: player, signedIn: authToken != nil)
        store(trackingURLs: tracking, for: videoId)
        if let next { store(nextInfo: next, for: videoId) }
        store(sponsorSegments: sponsor, for: videoId)  // a failed lookup (nil) is not stored
        if let dearrow { store(deArrowBranding: dearrow, for: videoId) }

        cacheLog.notice(
            "[prefetch] DONE \(videoId, privacy: .public) elapsed=\(elapsed, privacy: .public) playerInfo=\(player != nil, privacy: .public) tracking=\(tracking != nil, privacy: .public) next=\(next != nil, privacy: .public) sponsor=\(sponsor.map { String($0.count) } ?? "failed", privacy: .public) deArrow=\(dearrow != nil, privacy: .public)"
        )
        prefetchTasks.removeValue(forKey: videoId)
    }
}
