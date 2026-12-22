import Foundation
import os

private let tvHomeLog = Logger(subsystem: appSubsystem, category: "TVHome")

// MARK: - Recommended for You

extension TVHomeFeedViewModel {

    /// Called when the Recommended row nears its end.
    public func loadMoreRecommended() {
        // While a load replaces the feed, a page of the old one would mix into the new one.
        guard !isLoadingMoreRecommended, !isLoading, hasMoreRecommendations else { return }
        Task { await loadNextRecommendationPage() }
    }

    private var hasMoreRecommendations: Bool {
        recommendationsToken != nil || !sources.historyPicks.isEmpty || nextRelatedSeed() != nil
            || nextTrendingTopic < Self.trendingTopics.count
    }

    private var visibleRecommendedCount: Int { feed.rows.first { $0.kind == .recommended }?.videos.count ?? 0 }

    /// The next recommendation to fetch related videos for.
    private func nextRelatedSeed() -> Video? {
        sources.recommendations.first {
            !$0.isShort && !usedRelatedSeeds.contains($0.id)
        }
    }

    /// Recommended for You from its first page on.
    func startRecommendations(with firstPage: RecommendationsPage) {
        recommendationsToken = firstPage.token
        usedRelatedSeeds = []
        nextTrendingTopic = firstPage.usedTrending ? 1 : 0
        appendRecommendations(firstPage.videos)
    }

    /// Adds new videos (no Shorts, nothing already watched or there) to Recommended, a watch
    /// history pick after each.
    func appendRecommendations(_ videos: [Video]) {
        var known = Set((sources.recommendations + sources.history).map(\.id))
        for video in videos.filter({ !$0.isShort && known.insert($0.id).inserted }) {
            sources.recommendations.append(video)
            appendHistoryPick(known: &known)
        }
    }

    /// Adds the next watch history pick that isn't `known` to Recommended and returns it.
    @discardableResult
    private func appendHistoryPick(known: inout Set<String>) -> Video? {
        while let pick = sources.historyPicks.popFirst() {
            guard known.insert(pick.id).inserted else { continue }
            sources.recommendations.append(pick)
            sources.historyPickIDs.insert(pick.id)
            return pick
        }
        return nil
    }

    func filterDidChange(from old: FeedFilter) {
        recompose()
        // Hide AI Channels was just turned on: the videos already here haven't been looked up.
        guard old.aiChannels.isEmpty, !filter.aiChannels.isEmpty, !isLoading else { return }
        Task { filter.aiChannels = await lookUpAIChannels(sources.recommendations) }
    }

    /// Pages recommendations until enough show. An age filter can need more than YouTube's feed
    /// and the watch history picks.
    func fillRecommendations() async {
        let generation = loadGeneration
        var pages = 1
        while pages < Self.maxRecommendationPages, generation == loadGeneration,
            recommendationsToken != nil || !sources.historyPicks.isEmpty
                || (recommendedAge != .anyTime && hasMoreRecommendations),
            !Task.isCancelled
        {
            guard visibleRecommendedCount < Self.recommendedTarget else { return }
            await loadNextRecommendationPage()
            pages += 1
        }
    }

    /// Fetches until two more grid lines show: YouTube's next page while there is one, then
    /// the watch history picks, then related videos. A fetch whose videos are all filtered out
    /// doesn't end paging (no new card would appear to ask for more).
    private func loadNextRecommendationPage() async {
        guard !isLoadingMoreRecommended else { return }
        isLoadingMoreRecommended = true
        let generation = loadGeneration
        // A newer load has reset the flag and may have set it again for its own page.
        defer { if generation == loadGeneration { isLoadingMoreRecommended = false } }
        let before = visibleRecommendedCount
        for _ in 0..<Self.maxFetchesPerLoad where !Task.isCancelled {
            let videos: [Video]
            let source: String
            let hasTrending = nextTrendingTopic < Self.trendingTopics.count
            if let token = recommendationsToken {
                let page = await Self.recommendations(api, token: token, trendingTopic: nil)
                guard generation == loadGeneration else { return }
                recommendationsToken = page.token
                videos = page.videos
                source = "feed page"
            } else if !sources.historyPicks.isEmpty {
                var known = Set((sources.recommendations + sources.history).map(\.id))
                var shown = 0
                while shown < Self.loadMoreTarget, let pick = appendHistoryPick(known: &known) {
                    if recommendedAge.includes(pick) { shown += 1 }
                }
                videos = []
                source = "watch history"
            } else if let seed = nextRelatedSeed() {
                // Related videos of the recommendations come first: they follow the viewer's
                // taste. Trending (most viewed this week, worldwide) is only a last resort.
                usedRelatedSeeds.insert(seed.id)
                let related = await Self.relatedVideos(api, of: seed, moreResolutionBadges: moreResolutionBadges)
                guard generation == loadGeneration else { return }
                videos = related
                source = "related"
            } else if hasTrending {
                let topic = Self.trendingTopics[nextTrendingTopic]
                nextTrendingTopic += 1
                let trending = await Self.trending(api, topic: topic)
                guard generation == loadGeneration else { return }
                videos = trending
                source = "trending \(topic)"
            } else {
                break
            }
            let aiChannels = await lookUpAIChannels(videos)
            guard generation == loadGeneration else { return }
            filter.aiChannels = aiChannels
            appendRecommendations(videos)
            recompose()
            tvHomeLog.notice(
                "recommendations \(source, privacy: .public): \(videos.count) videos, visible=\(self.visibleRecommendedCount)"
            )
            if visibleRecommendedCount >= before + Self.loadMoreTarget { break }
        }
    }
}
