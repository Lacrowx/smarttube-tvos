import Foundation

extension InnerTubeAPI {
    // MARK: - Item renderers

    /// A feed item renderer that parses into a `Video`.
    struct VideoItemRenderer: Sendable {
        let key: String
        let parse: @Sendable (InnerTubeAPI, [String: Any]) -> Video?
    }

    /// Every item renderer that parses into a `Video`, in lookup order. `parseVideoGroup`, the
    /// Home shelf walker (`parseVideoGroupRows`) and `parseRelatedVideos` all find items here,
    /// so a new renderer type is added in this one place.
    static let videoItemRenderers: [VideoItemRenderer] = [
        // TVHTML5 (subs, history, home) — Android ItemWrapper.tileRenderer
        VideoItemRenderer(key: "tileRenderer") { $0.parseTileRenderer($1) },
        VideoItemRenderer(key: "videoRenderer") { $0.parseVideoRenderer($1) },
        VideoItemRenderer(key: "gridVideoRenderer") { $0.parseVideoRenderer($1) },
        VideoItemRenderer(key: "reelItemRenderer") { $0.parseReelItemRenderer($1) },
        VideoItemRenderer(key: "compactVideoRenderer") { $0.parseVideoRenderer($1) },
        // WEB VL<playlistId> browse (BUG-012: its own parser for shortBylineText/shortViewCountText)
        VideoItemRenderer(key: "playlistVideoRenderer") { $0.parsePlaylistVideoRenderer($1) },
        // WEB home v2, related videos (LockupItem in Android)
        VideoItemRenderer(key: "lockupViewModel") { $0.parseLockupViewModel($1) },
        // WEB search results: Shorts inside reelShelfRenderer items (2026-05-28)
        VideoItemRenderer(key: "shortsLockupViewModel") { $0.parseShortsLockupViewModel($1) },
    ]

    /// The item renderer in `dict` from `videoItemRenderers`: its key and its video (nil when it
    /// doesn't parse). nil when `dict` holds none of them.
    nonisolated func videoItem(in dict: [String: Any]) -> (key: String, video: Video?)? {
        for renderer in Self.videoItemRenderers {
            if let value = dict[renderer.key] as? [String: Any] {
                return (renderer.key, renderer.parse(self, value))
            }
        }
        return nil
    }

    // MARK: - Shared members-only detection
    //
    // Shared by parseTileRenderer and parsePlaylistVideoRenderer so members-only videos are dropped from both
    // renderer shapes.
    nonisolated func isMembersOnlyVideo(overlays: [[String: Any]]?, badges: [[String: Any]]?) -> Bool {
        if overlays?.contains(where: { $0["thumbnailOverlayMembershipBadgeRenderer"] != nil }) == true {
            return true
        }
        if let badges {
            return badges.contains { badge in
                guard let meta = badge["metadataBadgeRenderer"] as? [String: Any] else { return false }
                let iconType = (meta["icon"] as? [String: Any])?["iconType"] as? String ?? ""
                let label = meta["label"] as? String ?? ""
                return iconType.hasPrefix("MEMBERS") || label.lowercased().contains("member")
            }
        }
        return false
    }
}
