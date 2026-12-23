import Foundation
import os

private let tvHomeLog = Logger(subsystem: appSubsystem, category: "TVHome")

// MARK: - The viewer's own rows (a channel, a playlist or a topic)

extension TVHomeFeedViewModel {

    struct OwnRow: Sendable {
        var videos: [Video]
        var nextPageToken: String?
    }

    /// Fetches every own row again. Each keeps its videos until its new ones are there.
    func reloadOwnRows() {
        loadingOwnRows = []
        // A playlist of the previous account.
        if showsPreviousAccount { sources.ownRows = [:] }
        loadOwnRows(ownSources)
    }

    /// Fetches the rows just added or turned on.
    func loadMissingOwnRows() {
        // Before the first load there is no account yet; that load fetches them all.
        guard loadGeneration > 0 else { return }
        loadOwnRows(ownSources.filter { sources.ownRows[$0.id] == nil && !loadingOwnRows.contains($0.id) })
    }

    /// Called as the end of a topic's See All page nears.
    public func loadMoreOwnRow(_ source: HomeRowSource) {
        guard let row = sources.ownRows[source.id], let token = row.nextPageToken,
            loadingOwnRows.insert(source.id).inserted
        else { return }
        let api = api
        let generation = loadGeneration
        Task {
            let page = await Self.ownRow(api, source, page: token)
            guard generation == loadGeneration else { return }
            loadingOwnRows.remove(source.id)
            guard let page, var row = sources.ownRows[source.id] else { return }
            row.videos.appendNew(page.videos)
            row.nextPageToken = page.nextPageToken
            sources.ownRows[source.id] = row
            recompose()
        }
    }

    /// A video taken out of Watch Later or moved out of a playlist leaves that playlist's row, as it
    /// leaves the open playlist (`PlaylistViewModel`).
    func observeOwnPlaylistChanges() -> [Task<Void, Never>] {
        [
            observeNotifications(named: .watchLaterDidChange, for: self) { owner, note in
                guard note.userInfo?["added"] as? Bool == false, let videoId = note.userInfo?["videoId"] as? String
                else { return }
                owner.removeFromRows(of: PlaylistInfo.watchLaterID) { $0.id == videoId }
            },
            observeNotifications(named: .playlistEntryDidLeave, for: self) { owner, note in
                guard let playlistId = note.userInfo?["playlistId"] as? String,
                    let entryToken = note.userInfo?["entryToken"] as? String
                else { return }
                // By its entry token: a playlist can hold a video twice.
                owner.removeFromRows(of: playlistId) { $0.setVideoId == entryToken }
            },
        ]
    }

    private func removeFromRows(of playlistId: String, where leaves: (Video) -> Bool) {
        let rows = ownSources.filter {
            if case .playlist(let id, _) = $0 { return id == playlistId }
            return false
        }
        guard !rows.isEmpty else { return }
        for row in rows { sources.ownRows[row.id]?.videos.removeAll(where: leaves) }
        recompose()
    }

    private var ownSources: [HomeRowSource] {
        let inTopShelf = topShelf.sources(in: layout)
        return layout.rows.filter { $0.isOn || inTopShelf.contains($0.source) }.map(\.source).filter { $0.kind == nil }
    }

    private func loadOwnRows(_ rows: [HomeRowSource]) {
        let api = api
        let generation = loadGeneration
        for source in rows {
            loadingOwnRows.insert(source.id)
            Task {
                let row = await Self.ownRow(api, source)
                guard generation == loadGeneration else { return }
                loadingOwnRows.remove(source.id)
                guard let row else { return }
                sources.ownRows[source.id] = row
                // Not before the first paint: the featured videos would push the row down again.
                if !isLoading { recompose() }
            }
        }
    }

    /// A page of `source`'s videos, the first without a `token`; `nil` when the request failed.
    nonisolated static func ownRow(
        _ api: any InnerTubeAPIProtocol, _ source: HomeRowSource, page token: String? = nil
    ) async -> OwnRow? {
        do {
            var page: VideoGroup
            switch source {
            case .builtIn:
                return nil
            case .channel(let id, let title):
                page = try await api.fetchChannelVideos(channelId: id, continuationToken: token)
                page.videos = page.videos.named(after: Channel(id: id, title: title))
            case .playlist(let id, _):
                page = try await api.fetchPlaylistVideos(playlistId: id, continuationToken: token)
                if PlaylistViewModel.showsNewestFirst(id) {
                    page = try await PlaylistViewModel.newestFirst(page) {
                        try await api.fetchPlaylistVideos(playlistId: id, continuationToken: $0)
                    }
                }
            case .topic(let query, let order, let period):
                page = try await api.search(query: query, continuationToken: token, filter: order.filter(period))
                if order == .newest {
                    page.videos.sort { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
                }
            }
            var videos: [Video] = []
            videos.appendNew(page.videos)
            return OwnRow(videos: videos, nextPageToken: page.nextPageToken)
        } catch {
            tvHomeLog.error("own row failed: \(error.localizedDescription)")
            return nil
        }
    }
}
