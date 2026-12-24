import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

/// A TVHTML5 `tileRenderer`: an item of the signed-in Home, subscriptions, history and playlists.
/// (Android: TileItem.)
struct TileRenderer {
    private let tile: JSONNode
    private let header: JSONNode
    private let metadata: JSONNode
    private let overlays: ThumbnailOverlays
    /// Where the tile opens a video. History and subscriptions nest it under `innertubeCommand`, or
    /// use `navigationEndpoint` instead of `onSelectCommand`.
    private let watchEndpoint: JSONNode
    /// Where the tile opens a Short.
    private let reelEndpoint: JSONNode

    init(_ tile: JSONNode) {
        self.tile = tile
        header = tile["header", "tileHeaderRenderer"]
        metadata = tile["metadata", "tileMetadataRenderer"]
        overlays = ThumbnailOverlays(header["thumbnailOverlays"])
        let (select, navigation) = (tile["onSelectCommand"], tile["navigationEndpoint"])
        watchEndpoint = Self.endpoint(
            "watchEndpoint", in: [select, select["innertubeCommand"], navigation])
        reelEndpoint = Self.endpoint(
            "reelWatchEndpoint",
            in: [select, select["innertubeCommand"], navigation, navigation["innertubeCommand"]])
    }

    private static func endpoint(_ name: String, in commands: [JSONNode]) -> JSONNode {
        commands.lazy.map { $0[name] }.first { $0.object != nil } ?? JSONNode(nil)
    }

    /// REEL is a Short between videos, SHORTS one in the Shorts shelf of the subscriptions. The other
    /// types are ads, channels and playlists.
    private static let videoContentTypes = [
        "TILE_CONTENT_TYPE_VIDEO", "TILE_CONTENT_TYPE_REEL", "TILE_CONTENT_TYPE_SHORTS",
    ]

    static func video(in tile: JSONNode) throws(DroppedItem) -> Video {
        let contentType = tile["contentType"].string ?? "no contentType"
        guard videoContentTypes.contains(contentType) else { throw DroppedItem(contentType) }
        return try TileRenderer(tile).video()
    }

    private func video() throws(DroppedItem) -> Video {
        guard let id = videoId else { throw .noVideoID }
        guard !isMembersOnly else { throw .membersOnly }
        let published = publication
        return Video(
            id: id,
            title: metadata["title"].text ?? "",
            channelTitle: channelLine.text ?? menuChannelName ?? "",
            channelId: channelId,
            thumbnailURL: header["thumbnail", "thumbnails"].lastImageURL,
            duration: duration,
            viewCount: details.lazy.compactMap { $0["text"].text }.compactMap(YouTubeText.viewCount).first,
            publishedAt: published?.date,
            publishedTimeText: published?.text,
            isLive: overlays.hasStyle("LIVE"),
            isUpcoming: published?.isUpcoming ?? false,
            isShort: isShort(id: id),
            watchProgress: overlays.watchProgress,
            setVideoId: setVideoId,
            badges: details.compactMap { $0["badge", "metadataBadgeRenderer", "label"].string },
            feedbackPanel: tile.object.flatMap(FeedbackPanelRef.parse(fromTile:))
        )
    }

    // MARK: - IDs

    /// `contentId` is all that history tiles with a `commandExecutorCommand` have.
    private var videoId: String? {
        reelEndpoint["videoId"].string ?? watchEndpoint["videoId"].string ?? tile["contentId"].string
    }

    /// The playlist-entry token (not the video ID); removal from Watch Later needs it. Searched for
    /// when the endpoint has none: Watch Later tiles may not name a playlist.
    private var setVideoId: String? {
        watchEndpoint["playlistSetVideoId"].string ?? reelEndpoint["playlistSetVideoId"].string
            ?? Self.playlistEntryToken(in: tile)
    }

    /// Both keys only ever identify a playlist entry, so the first one found is the entry `node` stands for.
    static func playlistEntryToken(in node: JSONNode) -> String? {
        node.find { object in
            ["playlistSetVideoId", "setVideoId"].lazy.compactMap { object[$0].string }.first { !$0.isEmpty }
        }
    }

    // MARK: - The channel

    /// The tile's channel: in its watchEndpoint, else the "Go to channel" item of its long-press menu,
    /// else the page its name opens (related videos), else the @handle in that menu's subtitle
    /// ("ChannelName • @handle"). The TV home feed's tiles have none of them, only a panel to load
    /// (`FeedbackPanelRef`, `VideoChannelStore`).
    var channelId: String? {
        if let id = watchEndpoint["channelId"].string ?? tile["onSelectCommand"].browseId { return id }
        let menuItems = showMenu["menu", "menuRenderer", "items"].list
        if let id = menuItems.lazy.compactMap({
            $0["menuNavigationItemRenderer", "navigationEndpoint"].channelId
        }).first {
            return id
        }
        if let id = channelLine.bylineChannelId { return id }
        guard let subtitle = menuSubtitle, let at = subtitle.lastIndex(of: "@")
        else { return nil }
        return subtitle[at...].components(separatedBy: .whitespacesAndNewlines).first
    }

    private var showMenu: JSONNode { tile["onLongPressCommand", "showMenuCommand"] }
    private var menuSubtitle: String? { showMenu["subtitle", "simpleText"].string }

    /// The name in the menu's subtitle: the Shorts shelf's tiles have no metadata lines.
    private var menuChannelName: String? {
        guard let subtitle = menuSubtitle, let handle = subtitle.range(of: " • @", options: .backwards)
        else { return nil }
        return String(subtitle[..<handle.lowerBound])
    }

    /// The text object that names the channel: the first item of the first metadata line.
    var channelLine: JSONNode {
        metadata["lines"].list.first.flatMap { Self.items(ofLine: $0).first }?["text"] ?? JSONNode(nil)
    }

    private static func items(ofLine line: JSONNode) -> [JSONNode] {
        line["lineRenderer", "items"].list.map { $0["lineItemRenderer"] }
    }

    // MARK: - Below the title

    /// What the metadata lines below the channel hold: views, age, badges.
    private var details: [JSONNode] { metadata["lines"].list.dropFirst().flatMap(Self.items(ofLine:)) }

    private struct Publication {
        let date: Date
        let text: String
        let isUpcoming: Bool
    }

    /// "2 years ago", or "Scheduled for 5/27/26, 4:00 PM" for a video that hasn't started.
    private var publication: Publication? {
        for text in details.lazy.compactMap({ $0["text"].text }) {
            if let date = YouTubeText.relativeDate(text) {
                return Publication(date: date, text: YouTubeText.spellingOutRelativeDate(text), isUpcoming: false)
            }
            if let date = YouTubeText.scheduledDate(text) {
                return Publication(date: date, text: text, isUpcoming: true)
            }
        }
        return nil
    }

    /// YouTube lists these in Home, subscriptions and history, but they don't play without a
    /// membership. Some tiles only say so in a metadata line, as a text or as a badge.
    private var isMembersOnly: Bool {
        overlays.hasMembershipBadge || MetadataBadges(metadata["badges"]).isMembersOnly
            || details.contains {
                let text = $0["text"].text ?? $0["badge", "metadataBadgeRenderer", "label"].string
                return text?.lowercased().contains("members only") == true
            }
    }

    // MARK: - Shorts

    private var duration: TimeInterval? { overlays.lengthText.flatMap(YouTubeText.duration) }

    /// Any one signal is enough. The last two also sit on regular videos (shown near Shorts, or with
    /// a portrait trailer), so they count only up to a Short's length.
    private func isShort(id: String) -> Bool {
        let fits = ShortsLength.fits(duration, unknown: true)
        let signals: [(name: String, isSet: Bool)] = [
            ("style", tile["style"].string == "TILE_STYLE_YTLR_SHORTS"),
            ("reelWatchEndpoint", reelEndpoint.object != nil),
            ("overlay", overlays.hasStyle("SHORTS")),
            ("ustreamerConfig", fits && isShortsStream(watchEndpoint)),
            ("portrait", fits && header["thumbnail", "thumbnails"].hasPortraitImage),
        ]
        let set = signals.filter(\.isSet).map(\.name)
        if !set.isEmpty {
            tubeLog.debug("tile \(id, privacy: .public) is a Short: \(set, privacy: .public)")
        }
        return !set.isEmpty
    }
}
