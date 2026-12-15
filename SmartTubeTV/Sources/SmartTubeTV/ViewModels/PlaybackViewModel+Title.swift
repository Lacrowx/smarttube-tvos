import SmartTubeCore

extension PlaybackViewModel {
    /// The playing video's title as the cards show it: as uploaded, else in English. The player
    /// response's title, last, is in whatever language YouTube picked for it.
    var displayTitle: String {
        guard let current = currentVideo else { return "" }
        if let originalTitle, originalTitle.videoId == current.id { return originalTitle.title }
        if let cached = OriginalTitles.shared.cached(current.id) { return cached }
        if !current.title.isEmpty { return current.title }
        return nextTitle ?? playerInfo?.video.title ?? ""
    }

    func loadOriginalTitle(of videoId: String) {
        guard OriginalTitles.shared.cached(videoId) == nil else { return }
        Task {
            guard let title = await OriginalTitles.shared.load(videoId) else { return }
            originalTitle = (videoId, title)
        }
    }
}
