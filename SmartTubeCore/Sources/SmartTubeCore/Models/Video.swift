import Foundation

// MARK: - Video

public struct Video: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var title: String
    public var channelTitle: String
    public var channelId: String?
    public var description: String?
    public var thumbnailURL: URL?
    public var duration: TimeInterval?  // seconds
    public var viewCount: Int?
    public var publishedAt: Date?
    /// Raw relative-date text from the API (e.g. "2 years ago", "3 months ago").
    /// Preserved for display so the UI shows the honest approximation instead of
    /// formatting the computed `publishedAt` as a precise "May 12"-style string.
    public var publishedTimeText: String?
    public var isLive: Bool
    public var isUpcoming: Bool
    public var isShort: Bool
    /// True only when the API response explicitly provided a portrait thumbnail
    /// (i.e. from reelItemRenderer). False for Shorts detected via other signals
    /// (ustreamerConfig, reelWatchEndpoint, etc.) whose portrait thumbnail slot
    /// on YouTube's CDN returns a blank black image rather than a real thumb.
    public var hasPortraitThumbnail: Bool
    public var watchProgress: Double?  // 0.0 – 1.0
    public var playlistId: String?
    public var playlistIndex: Int?
    /// The playlist-entry token for this video within the playlist it was fetched from
    /// (InnerTube's `playlistVideoRenderer.setVideoId`). Distinct from `id` (the video ID) —
    /// a playlist can hold the same video more than once, so removing an item from a playlist
    /// (`ACTION_REMOVE_VIDEO`) is keyed by this token, not by video ID. `nil` when the video
    /// wasn't fetched as part of a playlist listing.
    public var setVideoId: String?
    public var badges: [String]
    // Feed feedback tokens (session-scoped, from InnerTube menuRenderer)
    public var notInterestedToken: String?  // "Not interested" — hide this video
    public var dontLikeToken: String?  // "Don't like this video"
    public var hideChannelToken: String?  // "Don't recommend channel"
    /// TV home tiles: where to load the tokens above when the tile carries none.
    public var feedbackPanel: FeedbackPanelRef?
    // MARK: DeArrow overrides (applied from VideoPreloadCache after cache consume)
    public var deArrowTitle: String?
    public var deArrowThumbnailTimestamp: Double?

    private enum CodingKeys: String, CodingKey {
        case id, title, channelTitle, channelId, description, thumbnailURL, duration
        case viewCount, publishedAt, publishedTimeText, isLive, isUpcoming, isShort, hasPortraitThumbnail
        case watchProgress, playlistId, playlistIndex, setVideoId, badges
        case notInterestedToken, dontLikeToken, hideChannelToken, feedbackPanel
        case deArrowTitle, deArrowThumbnailTimestamp
    }

    public init(
        id: String,
        title: String,
        channelTitle: String,
        channelId: String? = nil,
        description: String? = nil,
        thumbnailURL: URL? = nil,
        duration: TimeInterval? = nil,
        viewCount: Int? = nil,
        publishedAt: Date? = nil,
        publishedTimeText: String? = nil,
        isLive: Bool = false,
        isUpcoming: Bool = false,
        isShort: Bool = false,
        hasPortraitThumbnail: Bool = false,
        watchProgress: Double? = nil,
        playlistId: String? = nil,
        playlistIndex: Int? = nil,
        setVideoId: String? = nil,
        badges: [String] = [],
        notInterestedToken: String? = nil,
        dontLikeToken: String? = nil,
        hideChannelToken: String? = nil,
        feedbackPanel: FeedbackPanelRef? = nil
    ) {
        self.id = id
        self.title = title
        self.channelTitle = channelTitle
        self.channelId = channelId
        self.description = description
        self.thumbnailURL = thumbnailURL
        self.duration = duration
        self.viewCount = viewCount
        self.publishedAt = publishedAt
        self.publishedTimeText = publishedTimeText
        self.isLive = isLive
        self.isUpcoming = isUpcoming
        self.isShort = isShort
        self.hasPortraitThumbnail = hasPortraitThumbnail
        self.watchProgress = watchProgress
        self.playlistId = playlistId
        self.playlistIndex = playlistIndex
        self.setVideoId = setVideoId
        self.badges = badges
        self.notInterestedToken = notInterestedToken
        self.dontLikeToken = dontLikeToken
        self.hideChannelToken = hideChannelToken
        self.feedbackPanel = feedbackPanel
    }
}

extension Video {
    /// A playlist listed among videos (Library, Recommended).
    public var isPlaylist: Bool { playlistId == id }

    /// Played or listed as part of the Queue.
    public var isInQueue: Bool { playlistId == CurrentQueueStore.playlistID }
}

extension Video {
    /// Only the ID is required: a key another release doesn't write gets its default, so the
    /// stored lists (history, queue) can still read the video.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        channelTitle = try c.decodeIfPresent(String.self, forKey: .channelTitle) ?? ""
        channelId = try c.decodeIfPresent(String.self, forKey: .channelId)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        thumbnailURL = try c.decodeIfPresent(URL.self, forKey: .thumbnailURL)
        duration = try c.decodeIfPresent(TimeInterval.self, forKey: .duration)
        viewCount = try c.decodeIfPresent(Int.self, forKey: .viewCount)
        publishedAt = try c.decodeIfPresent(Date.self, forKey: .publishedAt)
        publishedTimeText = try c.decodeIfPresent(String.self, forKey: .publishedTimeText)
        isLive = try c.decodeIfPresent(Bool.self, forKey: .isLive) ?? false
        isUpcoming = try c.decodeIfPresent(Bool.self, forKey: .isUpcoming) ?? false
        isShort = try c.decodeIfPresent(Bool.self, forKey: .isShort) ?? false
        hasPortraitThumbnail = try c.decodeIfPresent(Bool.self, forKey: .hasPortraitThumbnail) ?? false
        watchProgress = try c.decodeIfPresent(Double.self, forKey: .watchProgress)
        playlistId = try c.decodeIfPresent(String.self, forKey: .playlistId)
        playlistIndex = try c.decodeIfPresent(Int.self, forKey: .playlistIndex)
        setVideoId = try c.decodeIfPresent(String.self, forKey: .setVideoId)
        badges = try c.decodeIfPresent([String].self, forKey: .badges) ?? []
        notInterestedToken = try c.decodeIfPresent(String.self, forKey: .notInterestedToken)
        dontLikeToken = try c.decodeIfPresent(String.self, forKey: .dontLikeToken)
        hideChannelToken = try c.decodeIfPresent(String.self, forKey: .hideChannelToken)
        feedbackPanel = try c.decodeIfPresent(FeedbackPanelRef.self, forKey: .feedbackPanel)
        deArrowTitle = try c.decodeIfPresent(String.self, forKey: .deArrowTitle)
        deArrowThumbnailTimestamp = try c.decodeIfPresent(Double.self, forKey: .deArrowThumbnailTimestamp)
    }
}

// MARK: - Chapter

/// A named time-range bookmark within a video.
public struct Chapter: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public let title: String
    public let startTime: TimeInterval  // seconds from the start
    public let thumbnailURL: URL?

    public init(title: String, startTime: TimeInterval, thumbnailURL: URL? = nil) {
        self.id = UUID()
        self.title = title
        self.startTime = startTime
        self.thumbnailURL = thumbnailURL
    }
}

extension [Chapter] {
    func oncePerStartTime() -> [Chapter] {
        var seen: Set<TimeInterval> = []
        return filter { seen.insert($0.startTime).inserted }
    }
}

// MARK: - Convenience helpers

public extension Video {
    /// "8K" or "4K" when YouTube marks the video so. It does in the account's feeds and in search,
    /// not on channel pages, among related videos only in `NextInfo.accountRelatedVideos`, and it
    /// never marks HDR.
    var resolutionBadge: String? {
        ["8K", "4K"].first(where: badges.contains)
    }

    var formattedDuration: String {
        guard let duration else { return "" }
        return formatDuration(duration)
    }

    var formattedViewCount: String {
        guard let viewCount else { return "" }
        switch viewCount {
        case 0..<1_000: return String(localized: "\(String(viewCount)) views")
        case 1_000..<1_000_000: return String(localized: "\(String(format: "%.1fK", Double(viewCount) / 1_000)) views")
        case 1_000_000..<1_000_000_000:
            return String(localized: "\(String(format: "%.1fM", Double(viewCount) / 1_000_000)) views")
        default: return String(localized: "\(String(format: "%.1fB", Double(viewCount) / 1_000_000_000)) views")
        }
    }

    /// High-quality thumbnail URL using YouTube's image CDN (480×360, always available).
    var highQualityThumbnailURL: URL? {
        URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
    }

    /// The pre-fetched feedback token for `iconType` (`NOT_INTERESTED`, `DISLIKE`,
    /// `BLOCK_CHANNEL`), if the feed response carried one.
    func feedbackToken(iconType: String) -> String? {
        switch iconType {
        case "NOT_INTERESTED": return notInterestedToken
        case "DISLIKE": return dontLikeToken
        case "BLOCK_CHANNEL": return hideChannelToken
        default: return nil
        }
    }

    /// YouTube progress at or above this counts as finished. Matches the 95 % cut-off
    /// `VideoStateStore` uses for local positions.
    static let remoteFinishedFraction = 0.95

    /// `true` when YouTube reports this video as (nearly) fully watched, for example after it
    /// was finished on a phone or the website.
    var isFinishedRemotely: Bool {
        (watchProgress ?? 0) >= Video.remoteFinishedFraction
    }

    /// The progress to show for this video, given the locally saved fraction. The local value
    /// is usually fresher, but when YouTube says the video is finished, that wins over an older
    /// local position (ported from SmartTube for Android).
    func resolvedWatchProgress(local: Double?) -> Double? {
        if isFinishedRemotely { return watchProgress }
        return local ?? watchProgress
    }

    /// Standard-definition thumbnail (640×480). Available for most videos.
    var sdThumbnailURL: URL? {
        URL(string: "https://i.ytimg.com/vi/\(id)/sddefault.jpg")
    }

    /// Medium-quality thumbnail (320×180, always available — last resort).
    var mqThumbnailURL: URL? {
        URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")
    }

    /// Ordered static CDN fallbacks to try when `thumbnailURL` fails.
    /// Priority: sddefault (640×480) → hqdefault (480×360) → mqdefault (320×180).
    var thumbnailFallbackURLs: [URL] {
        [sdThumbnailURL, highQualityThumbnailURL, mqThumbnailURL].compactMap { $0 }
    }

    /// 1280×720; only exists when the video was uploaded in HD (404 otherwise).
    var maxResThumbnailURL: URL? {
        URL(string: "https://i.ytimg.com/vi/\(id)/maxresdefault.jpg")
    }

    /// Fallbacks after `maxResThumbnailURL`: hq720 (1280×720, 16:9) → standard chain.
    var highResThumbnailFallbackURLs: [URL] {
        [URL(string: "https://i.ytimg.com/vi/\(id)/hq720.jpg")].compactMap { $0 } + thumbnailFallbackURLs
    }

    /// Portrait (9:16) thumbnail used for Shorts cards.
    /// YouTube generates `oardefault.jpg` (360×640) for every Short.
    var portraitThumbnailURL: URL? {
        URL(string: "https://i.ytimg.com/vi/\(id)/oardefault.jpg")
    }
}
