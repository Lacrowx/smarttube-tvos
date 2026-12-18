import Foundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

extension PlaybackEnvironment {
    /// The variant playlists of an HLS master playlist by height; none when it can't be fetched.
    /// - Parameter userAgent: a browser's by default: the manifest CDN may serve only 360p to iOS-app UAs.
    func hlsVariants(
        of playlist: URL, userAgent: String = InnerTubeClients.Web.userAgent
    ) async -> [Int: URL] {
        var request = URLRequest(url: playlist)
        request.setHeaders(StreamHeaders(userAgent: userAgent, fromYouTubePage: true))
        request.timeoutInterval = 8
        guard let (data, _) = try? await http.data(for: request, over: .shared),
            let text = String(data: data, encoding: .utf8)
        else {
            playerLog.notice("HLS manifest fetch failed — showing all quality options")
            return [:]
        }
        let variants = parseHLSMasterManifest(text, baseURL: playlist.deletingLastPathComponent())
        playerLog.notice("HLS manifest parsed: heights=\(variants.keys.sorted().reversed())")
        return variants
    }
}
