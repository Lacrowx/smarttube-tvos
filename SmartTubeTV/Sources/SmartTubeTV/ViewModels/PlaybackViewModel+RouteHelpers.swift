import AVFoundation
import SmartTubeCore

private let playerLog = CrashlyticsLogger(category: "Player")

extension PlaybackViewModel {
    /// Drops the WebM remux server and the AV1 playlist loader when `item`, which just became
    /// the current item, is not theirs: another route took over the video, so the server must
    /// stop (it also keeps the connection watch off) and the loader must not make a later
    /// quality pick act in place.
    func releaseRouteHelpers(notServing item: AVPlayerItem) {
        let asset = item.asset as? AVURLAsset
        if let server = webMRemuxServer, asset.map({ server.serves($0.url) }) != true {
            playerLog.notice("[route] another item is current: stopping the WebM remux server")
            server.stop()
            webMRemuxServer = nil
        }
        if let loader = av1PlaylistLoader, asset?.resourceLoader.delegate !== loader {
            playerLog.notice("[route] another item is current: releasing the AV1 playlist loader")
            av1PlaylistLoader = nil
        }
    }
}
