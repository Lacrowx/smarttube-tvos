import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

/// The header of a channel page: `c4TabbedHeaderRenderer`, or `pageHeaderRenderer` with its view model.
private struct ChannelHeader {
    let header: JSONNode
    let viewModel: JSONNode

    init(_ header: JSONNode) {
        self.header = header
        viewModel = header["content", "pageHeaderViewModel"]
    }

    var title: String? {
        header["title"].string ?? header["pageTitle"].string ?? viewModel["title"].text ?? viewModel["title"].string
    }

    var avatarURL: URL? {
        header["avatar", "thumbnails"].lastImageURL
            ?? viewModel["image", "decoratedAvatarViewModel", "avatar", "avatarViewModel", "image", "sources"]
            .lastImageURL
    }

    /// The widest channel-art image.
    var bannerURL: URL? {
        [
            header["tvBanner", "thumbnails"], header["banner", "thumbnails"],
            viewModel["banner", "imageBannerViewModel", "image", "sources"],
        ].lazy.compactMap(Self.widest).first
    }

    /// "46.9M subscribers". The view model only tells it from the handle and the number of videos by
    /// its words; requests ask for English.
    var subscriberCount: String? {
        header["subscriberCountText"].text
            ?? viewModel["metadata", "contentMetadataViewModel", "metadataRows"].list
            .flatMap { $0["metadataParts"].list }
            .compactMap { $0["text"].content }
            .first { $0.contains("subscriber") && !$0.hasPrefix("@") }
    }

    private static func widest(of images: JSONNode) -> URL? {
        images.list.max { ($0["width"].int ?? 0) < ($1["width"].int ?? 0) }?["url"].httpsURL
    }
}

extension JSONNode {
    /// An image address; YouTube leaves out the scheme of some.
    var httpsURL: URL? { string.flatMap { URL(string: $0.hasPrefix("//") ? "https:\($0)" : $0) } }
}

extension InnerTubeAPI {

    nonisolated func parseChannel(from json: [String: Any], channelId: String) throws -> (Channel, VideoGroup) {
        let answer = JSONNode(json)
        let renderers = answer["header"]
        let header = ChannelHeader(
            ["c4TabbedHeaderRenderer", "pageHeaderRenderer"].lazy.map { renderers[$0] }.first { $0.object != nil }
                ?? JSONNode(nil))
        let metadata = answer["metadata", "channelMetadataRenderer"]
        let title = header.title ?? ""
        tubeLog.notice(
            "parseChannel header keys=[\((renderers.object?.keys.joined(separator: ",")) ?? "nil", privacy: .public)] title='\(title, privacy: .public)'"
        )
        let channel = Channel(
            id: Self.canonicalChannelId(metadata, askedFor: channelId),
            title: title,
            description: header.header["description"].text ?? metadata["description"].string,
            thumbnailURL: header.avatarURL ?? metadata["avatar", "thumbnails"].lastImageURL,
            subscriberCount: header.subscriberCount,
            bannerURL: header.bannerURL
        )
        return (channel, try parseVideoGroup(from: json, title: title))
    }

    /// The page's own `UC…` ID: it was perhaps asked for by its @handle, and `Channel.id` must stay
    /// the same whichever way the page was opened (#185).
    private static func canonicalChannelId(_ metadata: JSONNode, askedFor channelId: String) -> String {
        guard let id = metadata["externalId"].string, id.hasPrefix("UC") else { return channelId }
        if id != channelId {
            tubeLog.notice(
                "parseChannel: externalId=\(id, privacy: .public) replaces browseId=\(channelId, privacy: .public)")
        }
        return id
    }

    nonisolated static func parseChannelBanner(header: [String: Any]?) -> URL? {
        ChannelHeader(JSONNode(header)).bannerURL
    }
}
