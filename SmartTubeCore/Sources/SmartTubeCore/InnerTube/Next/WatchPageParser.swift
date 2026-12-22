import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - What a `/next` response says about the video itself, and the videos beside it

extension InnerTubeAPI {

    // MARK: Title, description and date
    //
    // The player clients' `/player` requests carry no language, so YouTube answers with the title
    // and description in the language it picks (the uploader's translation into the viewer's, where
    // there is one). The WEB `/next` is asked for English, like the feeds whose titles the cards show.

    private static func primaryInfo(_ json: [String: Any]) -> JSONNode {
        object(named: "videoPrimaryInfoRenderer", in: json)
    }

    private static func object(named key: String, in json: [String: Any]) -> JSONNode {
        JSONNode(json).find { $0[key].object == nil ? nil : $0[key] } ?? JSONNode(nil)
    }

    /// The WEB response's title, or `nil` when it has none.
    nonisolated func parseTitle(from json: [String: Any]) -> String? {
        Self.primaryInfo(json)["title"].text.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The WEB response's description, or `nil` when it has none.
    nonisolated func parseDescription(from json: [String: Any]) -> String? {
        let info = Self.object(named: "videoSecondaryInfoRenderer", in: json)
        let text = info["attributedDescription", "content"].string ?? info["description"].text
        return text.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// When the video was published, or `nil` when the response doesn't say: from "2 days ago" or
    /// "Streamed 5 hours ago", else from "Dec 11, 2026".
    nonisolated func parsePublishedDate(from json: [String: Any]) -> Date? {
        let info = Self.primaryInfo(json)
        return info["relativeDateText"].text.flatMap(YouTubeText.relativeDate)
            ?? info["dateText"].text.flatMap(Self.dateFromDateText)
    }

    /// "Dec 11, 2026", also after a prefix such as "Premiered" or "Streamed live on".
    static func dateFromDateText(_ text: String) -> Date? {
        let pattern = #"[A-Z][a-z]{2} \d{1,2}, \d{4}"#
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return TextFormats.publishDate.date(from: String(text[range]))
    }

    // MARK: The account's like

    /// WEB has a `likeStatus` ("LIKE", "DISLIKE", "INDIFFERENT"); TV and WEB have the buttons,
    /// `segmentedLikeDislikeButtonRenderer`, with one toggled.
    nonisolated func parseLikeStatus(from json: [String: Any]) -> LikeStatus {
        let status = JSONNode(json).find { object -> LikeStatus? in
            switch object["likeStatus"].string {
            case "LIKE": return .like
            case "DISLIKE": return .dislike
            case .some: return LikeStatus.none
            case nil: break
            }
            let buttons = object["segmentedLikeDislikeButtonRenderer"]
            guard buttons.object != nil else { return nil }
            func isToggled(_ button: String) -> Bool {
                buttons[button, "toggleButtonRenderer", "isToggled"].bool ?? false
            }
            return isToggled("likeButton") ? .like : isToggled("dislikeButton") ? .dislike : LikeStatus.none
        }
        tubeLog.notice("parseLikeStatus → \(String(describing: status ?? .none), privacy: .public)")
        return status ?? .none
    }

    // MARK: Related videos and chapters

    /// Related videos, at most 25: any item renderer of `videoItemRenderers`, each video once.
    /// Shorts shelves are not related videos.
    nonisolated func parseRelatedVideos(from json: [String: Any]) -> [Video] {
        var videos: [Video] = []
        var seen = Set<String>()
        JSONNode(json).forEachObject { object in
            if object["reelShelfRenderer"].exists { return false }
            guard let (_, result) = Self.videoItem(in: object) else { return true }
            guard let video = try? result.get() else { return true }
            if seen.insert(video.id).inserted { videos.append(video) }
            return false
        }
        return Array(videos.prefix(25))
    }

    /// The related videos of the signed-in TV response: the rows below its player.
    nonisolated func parseAccountRelatedVideos(from json: [String: Any]) -> [Video] {
        let rows = JSONNode(json)["contents", "singleColumnWatchNextResults", "pivot"]
        return rows.object.map(parseRelatedVideos) ?? []
    }

    /// The video's chapters: `macroMarkersListItemRenderer`s of the engagement panels. Two panels
    /// carry the same list (the chapters one and the description's), so each start time counts once.
    nonisolated func parseChapters(from json: [String: Any]) -> [Chapter] {
        var chapters: [Chapter] = []
        JSONNode(json).forEachObject { object in
            let marker = object["macroMarkersListItemRenderer"]
            guard marker.object != nil else { return true }
            let start = marker["onTap", "watchEndpoint", "startTimeSeconds"]
            if let time = start.number?.doubleValue ?? start.string.flatMap(TimeInterval.init)
                ?? marker["timeDescription"].text.flatMap(YouTubeText.duration)
            {
                chapters.append(
                    Chapter(
                        title: marker["title"].text ?? "", startTime: time,
                        thumbnailURL: marker["thumbnail", "thumbnails"].lastImageURL))
            }
            return false
        }
        return chapters.sorted { $0.startTime < $1.startTime }.oncePerStartTime()
    }

    // MARK: Tokens

    /// The comments' continuation token: in the engagement panel whose identifier or title says "comment".
    nonisolated func parseCommentsContinuationToken(from json: [String: Any]) -> String? {
        let panels = JSONNode(json)["engagementPanels"].list.map { $0["engagementPanelSectionListRenderer"] }
        return panels.lazy.filter { panel in
            let names = [
                panel["panelIdentifier"].string, panel["header", "engagementPanelTitleHeaderRenderer", "title"].text,
            ]
            return names.contains { $0?.lowercased().contains("comment") == true }
        }.compactMap { $0["content"].find { NextPage.token(in: $0) } }.first
    }

    /// The token of the WEB menu's feedback item with this icon. Only the video's own menu: a related
    /// video's would hide that one.
    nonisolated func parseFeedbackToken(iconType: String, from json: [String: Any]) -> String? {
        JSONNode(json)["contents", "twoColumnWatchNextResults", "results"].find { object in
            let item = object["menuServiceItemRenderer"]
            guard item["icon", "iconType"].string == iconType else { return nil }
            return item["serviceEndpoint", "feedbackEndpoint", "feedbackToken"].string
        }
    }
}
