import AVFoundation
import Foundation
import os

/// Sends AVPlayer to the scrub-preview segments of a `TrackServer`, each once its turn comes.
final class PreviewSegmentLoader: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    /// What the preview playlist of a track names as the place of its segments.
    static func base(ofTrack track: Int) -> String { "\(scheme)://previews/\(track)/" }
    private static let scheme = "ytpreviews"

    private let segments = PreviewSegmentRedirector()
    private let address = OSAllocatedUnfairLock<URL?>(initialState: nil)
    /// The server's address, with a trailing slash.
    var server: URL? {
        get { address.withLock { $0 } }
        set { address.withLock { $0 = newValue } }
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let url = loadingRequest.request.url, url.scheme == Self.scheme, let server else { return false }
        segments.redirect(loadingRequest, to: server.appending(path: url.path()))
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        segments.cancel(loadingRequest)
    }
}
