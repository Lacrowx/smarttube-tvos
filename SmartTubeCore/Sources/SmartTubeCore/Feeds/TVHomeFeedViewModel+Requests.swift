import Foundation
import os

private let tvHomeLog = Logger(subsystem: appSubsystem, category: "TVHome")

// MARK: - Requests (nonisolated so they overlap)

extension TVHomeFeedViewModel {

    /// `nil` when the request failed.
    nonisolated static func subscriptions(_ api: any InnerTubeAPIProtocol) async -> [Video]? {
        do { return try await api.fetchSubscriptions().videos } catch {
            tvHomeLog.error("subscriptions failed: \(error.localizedDescription)")
            return nil
        }
    }

    struct RecommendationsPage: Sendable {
        var videos: [Video]
        var token: String?
        /// The page is a trending topic's (YouTube's feed was empty).
        var usedTrending = false
        var failed = false
    }

    /// YouTube's home feed. When it's empty (signed out, or no watch history yet), the
    /// `trendingTopic` page instead (`usedTrending`).
    nonisolated static func recommendations(
        _ api: any InnerTubeAPIProtocol, token: String?, trendingTopic: String?
    ) async -> RecommendationsPage {
        do {
            let rows = try await api.fetchHomeRows(continuationToken: token)
            var seen = Set<String>()
            let videos = rows.flatMap(\.videos).filter { seen.insert($0.id).inserted }
            let next = rows.last(where: { $0.nextPageToken != nil })?.nextPageToken
            if videos.isEmpty, let trendingTopic {
                return RecommendationsPage(videos: await trending(api, topic: trendingTopic), usedTrending: true)
            }
            return RecommendationsPage(videos: videos, token: next)
        } catch {
            tvHomeLog.error("recommendations failed: \(error.localizedDescription)")
            return RecommendationsPage(videos: [], failed: true)
        }
    }

    /// This week's most viewed videos about `topic`.
    nonisolated static func trending(_ api: any InnerTubeAPIProtocol, topic: String) async -> [Video] {
        var filter = SearchFilter()
        filter.sortOrder = .viewCount
        filter.uploadDate = .thisWeek
        filter.type = .video
        do {
            return try await api.search(query: topic, continuationToken: nil, filter: filter).videos
        } catch {
            tvHomeLog.error("trending \(topic, privacy: .public) failed: \(error.localizedDescription)")
            return []
        }
    }

    nonisolated static func shorts(_ api: any InnerTubeAPIProtocol) async -> [Video] {
        (try? await api.fetchShorts().videos) ?? []
    }

    nonisolated static func history(_ api: any InnerTubeAPIProtocol) async -> [Video] {
        (try? await api.fetchHistory().videos) ?? []
    }

    nonisolated static func playlists(_ api: any InnerTubeAPIProtocol) async -> [PlaylistInfo] {
        (try? await api.fetchUserPlaylists()) ?? []
    }

    nonisolated static func relatedVideos(
        _ api: any InnerTubeAPIProtocol, of video: Video, moreResolutionBadges: Bool
    ) async -> [Video] {
        (try? await api.fetchNextInfo(videoId: video.id))?
            .relatedVideos(moreResolutionBadges: moreResolutionBadges) ?? []
    }

    /// Related videos of the most recently watched videos (one per channel), taking turns. Those by
    /// several channels have no channel ID, so they are looked up like the signed-in Home's.
    func historyPicks(history: [Video]) async -> [Video] {
        let (api, moreResolutionBadges) = (api, moreResolutionBadges)
        // By title: a channel's ID is missing or an @handle in some feeds.
        var channels = Set<String>()
        let seeds = history.filter {
            !$0.isShort && channels.insert($0.channelTitle.isEmpty ? $0.id : $0.channelTitle).inserted
        }
        .prefix(Self.relatedSourceCount)
        let picks = await withTaskGroup(of: (Int, [Video]).self) { group in
            for (index, seed) in seeds.enumerated() {
                group.addTask {
                    let videos = await Self.relatedVideos(api, of: seed, moreResolutionBadges: moreResolutionBadges)
                    return (index, videos.filter { !$0.isShort })
                }
            }
            var lists = Array(repeating: [Video](), count: seeds.count)
            for await (index, videos) in group { lists[index] = videos }
            return HomeFeedComposer.interleaved(lists)
        }
        filter.aiChannels = await lookUpAIChannels(picks)
        return picks
    }
}
