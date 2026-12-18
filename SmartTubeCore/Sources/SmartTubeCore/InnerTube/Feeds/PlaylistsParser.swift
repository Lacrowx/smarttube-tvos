import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

/// Reads the playlists of an answer: the signed-in library.
enum PlaylistsParser {
    static func playlists(in answer: JSONNode) -> [PlaylistInfo] {
        var playlists: [PlaylistInfo] = []
        answer.forEachObject { object in
            guard let playlist = playlist(in: object) else { return true }
            playlists.append(playlist)
            return false
        }
        return playlists
    }

    private static func playlist(in object: JSONNode) -> PlaylistInfo? {
        if let renderer = ["playlistRenderer", "gridPlaylistRenderer", "compactPlaylistRenderer"]
            .lazy.map({ object[$0] }).first(where: { $0.object != nil }),
            let playlist = playlist(renderer)
        {
            return playlist
        }
        return playlist(tile: object["tileRenderer"]) ?? playlist(special: object["specialCollectionRenderer"])
    }

    /// WEB has the images at `thumbnails[0].thumbnails`, the TV grid at `thumbnail.thumbnails`.
    private static func playlist(_ renderer: JSONNode) -> PlaylistInfo? {
        guard let id = renderer["playlistId"].string,
            let title = renderer["title"].text ?? renderer["title"].string
        else { return nil }
        return PlaylistInfo(
            id: id, title: title,
            videoCount: renderer["videoCount"].string.flatMap { Int($0) }
                ?? renderer["videoCountText"].text.flatMap(YouTubeText.number)
                ?? renderer["videoCountShortText"].text.flatMap(YouTubeText.number),
            thumbnailURL: firstImages(
                renderer["thumbnails"].list.first?["thumbnails"], renderer["thumbnail", "thumbnails"]))
    }

    /// A playlist's tile opens a page ("VL" and the playlist's ID) where a video's has a watchEndpoint.
    private static func playlist(tile: JSONNode) -> PlaylistInfo? {
        let title = tile["metadata", "tileMetadataRenderer", "title"]
        guard let page = tile["onSelectCommand"].find(\.browseId), page.hasPrefix("VL"),
            let title = title.text ?? title.string
        else { return nil }
        return PlaylistInfo(
            id: String(page.dropFirst(2)), title: title, videoCount: nil,
            thumbnailURL: firstImages(
                tile["header", "tileHeaderRenderer", "thumbnail", "thumbnails"], tile["thumbnail", "thumbnails"],
                tile["thumbnails"].list.first?["thumbnails"]))
    }

    /// The TV library's system playlists: Watch Later ("WL"), Liked Videos ("LL").
    private static func playlist(special collection: JSONNode) -> PlaylistInfo? {
        guard let id = collection["collectionId"].string else { return nil }
        let details = collection["thumbnail", "collectionThumbnailRenderer", "details"].list
        return PlaylistInfo(
            id: id, title: collection["title"].text ?? id,
            videoCount: collection["videoCountText"].text.flatMap(YouTubeText.number)
                ?? collection["totalCountText"].text.flatMap(YouTubeText.number)
                ?? collection["videoCount"].string.flatMap { Int($0) },
            thumbnailURL: firstImages(
                collection["thumbnail", "thumbnails"], details.first?["thumbnails"],
                collection["thumbnailRenderer", "thumbnails"],
                collection["header", "specialCollectionHeaderRenderer", "thumbnail", "thumbnails"]))
    }

    private static func firstImages(_ lists: JSONNode?...) -> URL? {
        lists.lazy.compactMap { $0 }.first { $0.value is [Any] }?.lastImageURL
    }
}

extension InnerTubeAPI {

    /// Internal accessor so unit tests can exercise the playlist parser without a live network.
    nonisolated func parsePlaylistsForTesting(_ json: [String: Any]) throws -> [PlaylistInfo] {
        parsePlaylists(from: json)
    }

    nonisolated func parsePlaylists(from json: [String: Any]) -> [PlaylistInfo] {
        let playlists = PlaylistsParser.playlists(in: JSONNode(json))
        tubeLog.notice("parsePlaylists → \(playlists.count, privacy: .public) playlists")
        return playlists
    }
}
