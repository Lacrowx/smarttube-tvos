import Foundation

/// Why an item of a feed gives no video.
struct DroppedItem: Error, Equatable {
    let reason: String

    init(_ reason: String) { self.reason = reason }

    static let noVideoID = DroppedItem("no video ID")
    static let membersOnly = DroppedItem("members-only")
}

extension InnerTubeAPI {
    /// A feed item renderer that parses into a `Video`.
    struct VideoItemRenderer: Sendable {
        let key: String
        let video: @Sendable (JSONNode) throws(DroppedItem) -> Video
    }

    /// Every item renderer that parses into a `Video`, in lookup order. `parseVideoGroup`, the
    /// Home shelf walker (`parseVideoGroupRows`) and `parseRelatedVideos` all find items here,
    /// so a new renderer type is added in this one place.
    static let videoItemRenderers: [VideoItemRenderer] = [
        // TVHTML5 (subs, history, home)
        VideoItemRenderer(key: "tileRenderer", video: TileRenderer.video),
        VideoItemRenderer(key: "videoRenderer", video: VideoRenderer.video),
        VideoItemRenderer(key: "gridVideoRenderer", video: VideoRenderer.video),
        VideoItemRenderer(key: "reelItemRenderer", video: ReelItemRenderer.video),
        VideoItemRenderer(key: "compactVideoRenderer", video: VideoRenderer.video),
        VideoItemRenderer(key: "playlistVideoRenderer", video: PlaylistVideoRenderer.video),
        // WEB home v2, related videos
        VideoItemRenderer(key: "lockupViewModel", video: LockupViewModel.video),
        // WEB search results: Shorts inside reelShelfRenderer items
        VideoItemRenderer(key: "shortsLockupViewModel", video: ShortsLockupViewModel.video),
    ]

    /// The item renderer in `node` from `videoItemRenderers`: its key, and its video or why it has
    /// none. nil when `node` holds none of them.
    static func videoItem(in node: JSONNode) -> (key: String, result: Result<Video, DroppedItem>)? {
        for renderer in videoItemRenderers {
            guard let value = node.object?[renderer.key] else { continue }
            let item = JSONNode(value)
            guard item.object != nil else { continue }
            do throws(DroppedItem) {
                return (renderer.key, .success(try renderer.video(item)))
            } catch {
                return (renderer.key, .failure(error))
            }
        }
        return nil
    }
}

// MARK: - Shared by the renderers

/// The overlays on an item's thumbnail: its length, how much was watched, and what it is.
struct ThumbnailOverlays {
    private let overlays: [JSONNode]

    init(_ list: JSONNode) { overlays = list.list }

    private func timeStatus(_ overlay: JSONNode) -> JSONNode { overlay["thumbnailOverlayTimeStatusRenderer"] }

    var lengthText: String? { overlays.lazy.compactMap { timeStatus($0)["text"].text }.first }
    /// The style of the length badge: `DEFAULT`, `LIVE`, `UPCOMING` or `SHORTS`.
    func hasStyle(_ style: String) -> Bool { overlays.contains { timeStatus($0)["style"].string == style } }
    /// 0…1.
    var watchProgress: Double? {
        overlays.lazy.compactMap {
            $0["thumbnailOverlayResumePlaybackRenderer", "percentDurationWatched"].double
        }.first.map { $0 / 100 }
    }
    var hasMembershipBadge: Bool { overlays.contains { $0["thumbnailOverlayMembershipBadgeRenderer"].exists } }
}

/// The badges of an item: `metadataBadgeRenderer`s.
struct MetadataBadges {
    private let badges: [JSONNode]

    init(_ list: JSONNode) { badges = list.list.map { $0["metadataBadgeRenderer"] } }

    var labels: [String] { badges.compactMap { $0["label"].string } }
    var isLive: Bool { badges.contains { $0["style"].string == "BADGE_STYLE_TYPE_LIVE_NOW" } }
    var isMembersOnly: Bool {
        badges.contains {
            $0["icon", "iconType"].string?.hasPrefix("MEMBERS") == true
                || $0["label"].string?.lowercased().contains("member") == true
        }
    }
}

/// `ustreamerConfig` of a watch endpoint that YouTube marks as a Short: a protobuf with content
/// type 5. Regular videos have "GgIIAQ==" (1) or none. It also sits on long videos shown near
/// Shorts, so it only counts together with `ShortsLength`.
func isShortsStream(_ watchEndpoint: JSONNode) -> Bool {
    watchEndpoint["ustreamerConfig"].string == "GgIIBQ=="
}
