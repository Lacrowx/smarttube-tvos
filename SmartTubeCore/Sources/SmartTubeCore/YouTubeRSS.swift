import Foundation

// MARK: - YouTubeRSS
//
// Public Atom feeds, no authentication. The uploads playlist ID is the channel ID with "UC" replaced by "UU";
// a channel_id= URL covers channels that don't follow that mapping.

public enum YouTubeRSS {

    // MARK: - Playlist ID derivation

    /// Converts a YouTube channel ID ("UCxxxx") to its uploads playlist ID ("UUxxxx").
    /// YouTube's RSS playlist feed uses this ID, not the channel ID directly.
    public static func uploadsPlaylistId(from channelId: String) -> String {
        guard channelId.hasPrefix("UC") else { return channelId }
        return "UU" + channelId.dropFirst(2)
    }

    // MARK: - Feed URLs

    /// Primary feed URL: uses the uploads playlist ID.
    /// Returns the last ~15 videos from the channel.
    public static func feedURL(for channelId: String) -> URL {
        let playlistId = uploadsPlaylistId(from: channelId)
        // URL is statically constructed from known-safe components — force-unwrap is intentional.
        // swiftlint:disable:next force_unwrap
        return URL(string: "https://www.youtube.com/feeds/videos.xml?playlist_id=\(playlistId)")!
    }

    /// Fallback feed URL: uses the channel ID directly.
    /// Used when the playlist variant returns 404 (e.g. handle-based or legacy channels).
    public static func fallbackFeedURL(for channelId: String) -> URL {
        // swiftlint:disable:next force_unwrap
        return URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=\(channelId)")!
    }

    // MARK: - Shorts feed URLs

    /// Converts a YouTube channel ID ("UCxxxx") to its Shorts playlist ID ("UUSHxxxx").
    /// NOTE: This is undocumented YouTube behaviour — treat as best-effort. If YouTube
    /// changes the prefix, the Shorts feed returns empty/nil and enrichment is skipped.
    public static func shortsPlaylistId(from channelId: String) -> String {
        guard channelId.hasPrefix("UC") else { return channelId }
        return "UUSH" + channelId.dropFirst(2)
    }

    public static func shortsFeedURL(for channelId: String) -> URL {
        let playlistId = shortsPlaylistId(from: channelId)
        // swiftlint:disable:next force_unwrap
        return URL(string: "https://www.youtube.com/feeds/videos.xml?playlist_id=\(playlistId)")!
    }
}
