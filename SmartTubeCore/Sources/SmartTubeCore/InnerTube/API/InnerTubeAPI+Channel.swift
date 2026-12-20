import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Channel endpoints

extension InnerTubeAPI {

    public func fetchChannel(channelId: String) async throws -> (channel: Channel, videos: VideoGroup) {
        // @handle strings are not valid browseIds — resolve to the real UC… channel ID first.
        let resolvedId: String
        if channelId.hasPrefix("@") {
            tubeLog.notice("fetchChannel resolving handle \(channelId, privacy: .public)")
            resolvedId = try await resolveChannelHandle(channelId)
            tubeLog.notice("fetchChannel resolved \(channelId, privacy: .public) → \(resolvedId, privacy: .public)")
        } else {
            resolvedId = channelId
        }
        var body = makeBody(client: .web)
        body["browseId"] = resolvedId
        tubeLog.notice("fetchChannel browseId=\(resolvedId, privacy: .public)")
        let data = try await sendRecorded(profile: .web, endpoint: "browse", body: body)
        return try await parsedFeed(data, of: .videos, isEmpty: \.1.videos.isEmpty) {
            try self.parseChannel(from: $0, channelId: resolvedId)
        }
    }

    /// The About tab (params `EgVhYm91dA==`) returns metadata only, so it is much smaller than a channel page.
    public func fetchChannelThumbnailURL(channelId: String) async throws -> URL? {
        let resolvedId: String
        if channelId.hasPrefix("@") {
            resolvedId = try await resolveChannelHandle(channelId)
        } else {
            resolvedId = channelId
        }
        var body = makeBody(client: .web)
        body["browseId"] = resolvedId
        body["params"] = "EgVhYm91dA=="  // About tab — header only, no video grid
        let data = try await send(profile: .web, endpoint: "browse", body: body)
        let (channel, _) = try parseChannel(from: data, channelId: resolvedId)
        return channel.thumbnailURL
    }

    public func fetchChannelVideos(channelId: String, continuationToken: String? = nil) async throws -> VideoGroup {
        var body = makeBody(client: .web, continuationToken: continuationToken)
        if continuationToken == nil {
            body["browseId"] = channelId
            body["params"] = "EgZ2aWRlb3PyBgQKAjoA"  // "Videos" tab parameter
        }
        let videosParams = (body["params"] as? String) ?? "nil"
        tubeLog.notice(
            "fetchChannelVideos browseId=\(channelId, privacy: .public) hasContinuation=\(continuationToken != nil, privacy: .public) params=\(videosParams, privacy: .public)"
        )
        let data = try await sendRecorded(profile: .web, endpoint: "browse", body: body)
        return try await parsedFeed(data, of: .videos, isEmpty: \.isEmpty) {
            try self.parseVideoGroup(from: $0, title: nil)
        }
    }

    // MARK: - Private channel helpers

    /// Some legacy custom-URL channels (GitHub #79, `@nieuwsuur`) make `resolve_url` return a `urlEndpoint`
    /// with no `browseId`, and `/browse` rejects `@handle` (HTTP 400); fall back to searching for the handle.
    private func resolveChannelHandle(_ handle: String) async throws -> String {
        let handleURL = "https://www.youtube.com/\(handle)"
        var body = makeBody(client: .web)
        body["url"] = handleURL
        tubeLog.notice("resolveChannelHandle url=\(handleURL, privacy: .public)")
        do {
            let data = try await send(profile: .web, endpoint: "navigation/resolve_url", body: body)
            // Standard shape: { "endpoint": { "browseEndpoint": { "browseId": "UCxxx" } } }
            if let browseId = JSONNode(data)["endpoint"].browseId, !browseId.isEmpty {
                tubeLog.notice(
                    "resolveChannelHandle resolved \(handle, privacy: .public) → \(browseId, privacy: .public)")
                return browseId
            }
            // Some channels return a urlEndpoint instead of browseEndpoint — fall through.
            let topKeys = data.keys.joined(separator: ", ")
            tubeLog.warning(
                "resolveChannelHandle: unexpected response keys=[\(topKeys, privacy: .public)] — trying search fallback"
            )
        } catch {
            // resolve_url threw (e.g. HTTP error, consent wall in EU) — fall through.
            tubeLog.warning(
                "resolveChannelHandle: resolve_url threw \(error, privacy: .public) — trying search fallback")
        }
        if let found = try await searchForChannelHandle(handle) {
            tubeLog.notice(
                "resolveChannelHandle: search fallback resolved \(handle, privacy: .public) → \(found, privacy: .public)"
            )
            return found
        }
        // Last resort: pass the handle through unchanged. YouTube's /browse
        // endpoint accepts @handle as a browseId for most (but not all) channels.
        tubeLog.warning("resolveChannelHandle: search fallback found no match — falling back to handle-as-browseId")
        return handle
    }

    /// Searches for `handle` (e.g. "@nieuwsuur") and returns the `UC…` channel ID
    /// of the first `channelRenderer` result whose `canonicalBaseUrl` matches it.
    private func searchForChannelHandle(_ handle: String) async throws -> String? {
        let query = handle.hasPrefix("@") ? String(handle.dropFirst()) : handle
        var body = makeBody(client: .web)
        body["query"] = query
        body["params"] = "EgIQAg%3D%3D"  // search filter: channels only
        let data = try await send(profile: .web, endpoint: "search", body: body)
        let targetPath = "/" + handle.lowercased()

        return JSONNode(data).find { object in
            let renderer = object["channelRenderer"]
            let path = renderer["longBylineText", "runs"].list.first?[
                "navigationEndpoint", "browseEndpoint", "canonicalBaseUrl"]
            guard let id = renderer["channelId"].string, !id.isEmpty, path?.string?.lowercased() == targetPath
            else { return nil }
            return id
        }
    }
}
