/// Serves app-generated HLS playlists (see `DASHToHLS`) to AVFoundation. The media segments
/// they list stay https:// byte ranges that AVPlayer fetches natively (AVAssetResourceLoader
/// cannot serve HLS segment data) or from `IPv4StreamServer` where it can't, the scrub previews'
/// once their turn comes (`ScrubPreviews`).

import AVFoundation
import Foundation
import SmartTubeCore

final class InMemoryPlaylistLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    static let scheme = "ytlocalhls"

    /// Immutable after init.
    private let playlists: [String: Data]
    private let segmentServer: IPv4StreamServer?
    private let previewSegments = PreviewSegmentRedirector()

    init(playlists: [String: String], segmentServer: IPv4StreamServer?) {
        self.playlists = playlists.mapValues { Data((segmentServer?.localized(playlist: $0) ?? $0).utf8) }
        self.segmentServer = segmentServer
    }

    func stop() { segmentServer?.stop() }

    /// The master playlist text (`master.m3u8`), for Stats for Nerds.
    var multivariantPlaylist: String? { playlists["master.m3u8"].flatMap { String(bytes: $0, encoding: .utf8) } }

    /// `ytlocalhls://playlist/<name>`
    static func url(for name: String) -> URL? {
        URL(string: "\(scheme)://playlist/\(name)")
    }

    func makeAsset(multivariantName: String) -> AVURLAsset? {
        guard let url = Self.url(for: multivariantName) else { return nil }
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: .global(qos: .userInitiated))
        return asset
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let url = loadingRequest.request.url, url.scheme == Self.scheme else { return false }
        if let segment = ScrubPreviews.segment(of: url),
            let realURL = URL(string: "https" + segment.absoluteString.dropFirst(Self.scheme.count))
        {
            previewSegments.redirect(loadingRequest, to: segmentServer?.address(of: realURL) ?? realURL)
            return true
        }
        guard let data = playlists[url.lastPathComponent] else { return false }
        if let info = loadingRequest.contentInformationRequest {
            // UTI, not MIME — a MIME type here fails with CoreMediaErrorDomain -12881.
            info.contentType = "public.m3u-playlist"
            info.contentLength = Int64(data.count)
            info.isByteRangeAccessSupported = false
        }
        loadingRequest.dataRequest?.respond(with: data)
        loadingRequest.finishLoading()
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        previewSegments.cancel(loadingRequest)
    }
}
