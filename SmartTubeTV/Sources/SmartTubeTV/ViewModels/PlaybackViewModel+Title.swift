import SmartTubeCore

extension PlaybackViewModel {
    /// The playing video's title as the cards show it: DeArrow's when that is on, as uploaded, else in English. The player
    /// response's title, last, is in whatever language YouTube picked for it.
    var displayTitle: String {
        guard let current = currentVideo else { return "" }
        if settings.deArrowEnabled, let title = current.deArrowTitle ?? deArrow.cached(current.id)?.title {
            return title
        }
        if let originalTitle = session.originalTitle { return originalTitle }
        if let cached = OriginalTitles.shared.cached(current.id) { return cached }
        if !current.title.isEmpty { return current.title }
        return nextTitle ?? playerInfo?.video.title ?? ""
    }

    func loadTitles(of load: PlaybackSession) {
        let videoId = load.video.id
        if OriginalTitles.shared.cached(videoId) == nil {
            Task {
                guard let title = await OriginalTitles.shared.load(videoId) else { return }
                load.originalTitle = title
            }
        }
        guard settings.deArrowEnabled else { return }
        Task {
            guard let title = await deArrow.branding(for: videoId)?.title else { return }
            load.video.deArrowTitle = title
            if isCurrentLoad(load) { updateNowPlayingInfo() }
        }
    }
}
