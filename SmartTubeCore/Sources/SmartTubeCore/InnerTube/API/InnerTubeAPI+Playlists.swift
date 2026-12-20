import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Playlist endpoints

extension InnerTubeAPI {

    // MARK: - Public endpoints

    public func fetchUserPlaylists() async throws -> [PlaylistInfo] {
        var body = makeBody(client: .tv)
        body["browseId"] = "FElibrary"
        let data = try await sendRecorded(profile: .tv, endpoint: "browse", body: body)
        // Log the second-level structure so it's easy to diagnose mismatches
        // if the live response shape differs from the mock.
        let contentsKeys = JSONNode(data.json)["contents"].object.map { Array($0.keys) } ?? []
        tubeLog.notice("fetchUserPlaylists FElibrary contents keys: \(contentsKeys, privacy: .public)")
        var playlists = try await parsedFeed(data, of: .playlists, isEmpty: \.isEmpty) {
            self.parsePlaylists(from: $0)
        }
        // Watch Later is a special system playlist. On the TVHTML5 FElibrary
        // response it appears as a specialCollectionRenderer / video-item shelf rather
        // than a gridPlaylistRenderer, so parsePlaylists never picks it up. Prepend it
        // explicitly — it is always available for authenticated users and always uses
        // the fixed browse ID VLWL (handled correctly by fetchPlaylistVideos).
        if !playlists.contains(where: { $0.id == PlaylistInfo.watchLaterID }) {
            playlists.insert(PlaylistInfo(id: PlaylistInfo.watchLaterID, title: "Watch Later"), at: 0)
        }
        return playlists
    }

    public func fetchPlaylistVideos(playlistId: String, continuationToken: String? = nil) async throws -> VideoGroup {
        let isAuth = authToken != nil
        var body = makeBody(
            client: isAuth ? .tv : .web,
            continuationToken: continuationToken)
        if continuationToken == nil {
            body["browseId"] = "VL\(playlistId)"
        }
        let data =
            isAuth
            ? try await sendRecorded(profile: .tv, endpoint: "browse", body: body)
            : try await sendRecorded(profile: .web, endpoint: "browse", body: body)
        return try await parsedFeed(data, of: .videos, isEmpty: \.isEmpty) {
            try self.parseVideoGroup(from: $0, title: nil)
        }
    }
}
