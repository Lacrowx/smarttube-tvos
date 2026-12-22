import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

extension InnerTubeAPI {

    /// The channels of the TV guide (`/guide`): its `guideEntryRenderer`s that open a channel, not
    /// Home or Trending. Sorted by name, as in `LocalSubscriptionStore`.
    nonisolated func parseGuideChannels(from json: [String: Any]) -> [Channel] {
        channels(in: json, renderer: "guideEntryRenderer") { entry in
            guard let id = entry["navigationEndpoint"].browseId, id.hasPrefix("UC") || id.hasPrefix("@")
            else { return nil }
            let avatars = ["thumbnail", "thumbnailDetails", "icon"].lazy.compactMap {
                entry[$0, "thumbnails"].lastImageURL
            }
            return Channel(
                id: id, title: entry["formattedTitle"].text ?? entry["title"].string ?? "",
                thumbnailURL: avatars.first)
        }
    }

    /// The channels of the TV subscriptions feed, for when the guide has none: it has a tab for each.
    /// Without tabs, the channels of its videos, which have no avatars.
    nonisolated func parseSubscribedChannels(from json: [String: Any]) -> [Channel] {
        let tabs = channels(in: json, renderer: "tabRenderer") { tab in
            guard let id = tab["endpoint", "browseEndpoint", "params"].decodedProtobuf?.firstMatch(of: /UC[\w-]{22}/)
            else { return nil }
            return Channel(
                id: String(id.output), title: tab["title"].string ?? "",
                thumbnailURL: tab["thumbnail", "thumbnails"].lastImageURL)
        }
        if !tabs.isEmpty { return tabs }
        return channels(in: json, renderer: "tileRenderer") { tile in
            guard tile["contentType"].string == "TILE_CONTENT_TYPE_VIDEO" else { return nil }
            let renderer = TileRenderer(tile)
            guard let id = renderer.channelId, !id.isEmpty else { return nil }
            return Channel(id: id, title: renderer.channelLine.text(ofChannel: id) ?? "")
        }
    }

    nonisolated private func channels(
        in json: [String: Any], renderer key: String, _ read: (JSONNode) -> Channel?
    ) -> [Channel] {
        var channels: [Channel] = []
        var seen = Set<String>()
        JSONNode(json).forEachObject { object in
            let renderer = object[key]
            guard renderer.object != nil else { return true }
            if let channel = read(renderer), seen.insert(channel.id).inserted { channels.append(channel) }
            return false
        }
        channels.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        tubeLog.notice(
            "\(key, privacy: .public) → \(channels.count, privacy: .public) channels, \(channels.count { $0.thumbnailURL != nil }, privacy: .public) with an avatar"
        )
        return channels
    }
}
