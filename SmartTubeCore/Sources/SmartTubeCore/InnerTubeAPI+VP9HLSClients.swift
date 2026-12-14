import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Clients with VisionOS's VP9 HLS ladder
//
// Fallbacks for VisionOS: each answers with an HLS manifest of VP9 up to 2160p (SDR and HDR)
// plus H.264 up to 1080p, without a PO token or the player script.

extension InnerTubeAPI {

    /// The YouTube Studio for iOS client, with its HLS manifest asking for VisionOS's codec set.
    /// Keeps the manifest as served (H.264 only) when the CDN refuses the rewritten one, as it
    /// will once YouTube signs `dover`.
    public func fetchPlayerInfoIOSProducer(videoId: String) async throws -> PlayerInfo {
        let info = try await withIPv4Fallback {
            let body = playerBody(.iOSProducer, videoId: videoId, visitorDataInClient: true, wantsHTML5: true)
            let data = try await send(profile: .iOSProducer, endpoint: "player", body: body)
            return try await parsed(data) { try self.parsePlayerInfo(from: $0, videoId: videoId) }
        }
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

    /// The Google app for iOS client.
    public func fetchPlayerInfoIOSGoogleApp(videoId: String) async throws -> PlayerInfo {
        try await withIPv4Fallback {
            let body = playerBody(.iOSGoogleApp, videoId: videoId, visitorDataInClient: true, wantsHTML5: true)
            let data = try await send(profile: .iOSGoogleApp, endpoint: "player", body: body)
            return try await parsed(data) { try self.parsePlayerInfo(from: $0, videoId: videoId) }
        }
    }

    private func servesManifest(_ url: URL, userAgent: String) async -> Bool {
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await session.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}
