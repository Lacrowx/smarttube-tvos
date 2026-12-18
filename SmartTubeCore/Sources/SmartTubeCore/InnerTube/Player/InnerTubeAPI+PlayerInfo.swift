import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - A video's streams

extension InnerTubeAPI {

    public func fetchPlayerInfo(videoId: String, client: PlayerClient) async throws -> PlayerInfo {
        switch client {
        case .visionOS: try await fetchPlayerInfoWithSeededSession(videoId: videoId)
        case .iOSProducer: await withVP9Manifest(try await requestPlayerInfo(videoId: videoId, client: client))
        default: try await requestPlayerInfo(videoId: videoId, client: client)
        }
    }

    private func requestPlayerInfo(videoId: String, client: PlayerClient) async throws -> PlayerInfo {
        guard !client.isSignedIn else { return try await sendPlayerRequest(videoId: videoId, client: client) }
        return try await withIPv4Fallback { try await sendPlayerRequest(videoId: videoId, client: client) }
    }

    private func sendPlayerRequest(videoId: String, client: PlayerClient) async throws -> PlayerInfo {
        // androidVR sends the timestamp when it is known, but plays without it.
        let timestamp = client == .androidVR ? await fetchSignatureTimestampIfNeeded() : client.signatureTimestamp
        let body = playerBody(
            client.profile, videoId: videoId, visitorDataInClient: client.wantsHTML5 && !client.isSignedIn,
            wantsHTML5: client.wantsHTML5, signatureTimestamp: timestamp)
        let data = try await send(profile: client.profile, endpoint: "player", body: body)
        return try await parsed(data) {
            try self.parsePlayerInfo(from: $0, videoId: videoId, acceptsSignatureCipher: client.isSignedIn)
        }
    }

    // MARK: - visionOS's session

    /// visionOS needs the session of a watch page, a full HTML download, so a seeded one is reused until
    /// `visitorData` changes (network switch, browse response) or YouTube rejects it.
    private func fetchPlayerInfoWithSeededSession(videoId: String) async throws -> PlayerInfo {
        let reusingSession = visitorData != nil && visitorData == visionOSSeededVisitorData
        if !reusingSession {
            await seedVisionOSSession(videoId: videoId)
        }
        do {
            return try await requestPlayerInfo(videoId: videoId, client: .visionOS)
        } catch let error where reusingSession && !Task.isCancelled {
            // A refused network refuses the new session too: asking again only adds requests.
            if case APIError.ipBlocked = error { throw error }
            tubeLog.notice("VisionOS reused session failed (\(error.localizedDescription)) — reseeding")
            await seedVisionOSSession(videoId: videoId)
            return try await requestPlayerInfo(videoId: videoId, client: .visionOS)
        }
    }

    // MARK: - iOSProducer's manifest

    /// `info` with its HLS manifest asking for visionOS's codec set. Keeps the manifest as served
    /// (H.264 only) when the CDN refuses the rewritten one, as it will once YouTube signs `dover`.
    private func withVP9Manifest(_ info: PlayerInfo) async -> PlayerInfo {
        guard let hlsURL = info.hlsURL, let vp9URL = InnerTubeClients.IOSProducer.vp9ManifestURL(hlsURL) else {
            return info
        }
        guard await servesManifest(vp9URL, userAgent: InnerTubeClients.IOSProducer.userAgent) else {
            tubeLog.notice("iOSProducer: VP9 manifest refused — keeping the H.264 one")
            return info
        }
        return PlayerInfo(
            video: info.video, formats: info.formats, hlsURL: vp9URL, dashURL: info.dashURL,
            captionTracks: info.captionTracks, trackingURLs: info.trackingURLs, endCards: info.endCards)
    }

    private func servesManifest(_ url: URL, userAgent: String) async -> Bool {
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await session.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}
