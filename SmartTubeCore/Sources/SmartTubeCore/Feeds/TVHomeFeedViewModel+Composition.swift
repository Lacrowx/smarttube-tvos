import Foundation

// What Home and the Top Shelf are composed from.

extension TVHomeFeedViewModel {
    var feedInput: HomeFeedInput {
        let rows = layout.rows.filter { $0.isOn && !(filter.hidesShorts && $0.source == .builtIn(.shorts)) }
        return HomeFeedInput(
            subscriptions: sources.subscriptions,
            recommendations: sources.recommendations,
            historyPickIDs: sources.historyPickIDs,
            history: sources.history,
            shorts: sources.shorts,
            playlists: sources.playlists,
            isSignedIn: hasAuthToken,
            showFeatured: showFeatured,
            rows: rows.map(\.source),
            ownRowVideos: sources.ownRows.mapValues(\.videos),
            recommendedAge: recommendedAge,
            filter: filter)
    }

    /// What `topShelf` chose, with the videos Home features instead. Nil when the Top Shelf should stay as
    /// it is: nothing has loaded yet, or the account's feeds didn't.
    public var topShelfRows: [TopShelfRow]? {
        guard loadedAt != nil else { return nil }
        if showsPreviousAccount { return [] }
        guard !lastLoadFailed else { return nil }
        var input = feedInput
        input.showFeatured = false
        input.rows = topShelf.sources(in: layout)
        let rows = HomeFeedComposer.compose(input).rows
            .map { TopShelfRow(source: $0.source, videos: $0.videos) }
            .filter { !$0.videos.isEmpty }
        guard topShelf.isMixed, !rows.isEmpty else { return rows }
        let spots = topShelf.spots(in: layout).map { spot in rows.first { $0.source == spot }?.videos ?? [] }
        return [TopShelfRow(source: nil, videos: HomeFeedComposer.interleaved(spots))]
    }
}
