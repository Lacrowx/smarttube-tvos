/// Serves the HLS playlists of the native HLS path through URLSession so they are fetched
/// with the playback User-Agent and the youtube.com origin, which
/// AVURLAssetHTTPHeaderFieldsKey does not reliably pass through CoreMedia's HLS stack.
/// On the way it filters the multivariant playlist to the allowed codecs and height, keeps
/// the original-audio variants, adds the scrub-preview track and fills in missing segment
/// durations. Media segments are not proxied: AVPlayer fetches them itself, the preview track's
/// once their turn comes (`ScrubPreviews`), or from `IPv4StreamServer` where it can't.

import AVFoundation
import Foundation
import SmartTubeCore
import os.log

private let proxyScheme = "ytwebhls"
private let proxyLog = Logger(subsystem: appSubsystem, category: "HLSProxy")

// MARK: - URL scheme helpers

extension URL {
    var proxyURL: URL? {
        guard var c = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return nil }
        c.scheme = proxyScheme
        return c.url
    }
    var realURL: URL? {
        guard scheme == proxyScheme,
            var c = URLComponents(url: self, resolvingAgainstBaseURL: false)
        else { return nil }
        c.scheme = "https"
        return c.url
    }
}

// MARK: - YTHLSProxyLoader

/// `AVAssetResourceLoaderDelegate` that forwards every proxied HLS request through
/// `URLSession.shared` with the playback User-Agent header.
/// Holds a strong reference to itself via the asset to keep it alive.
final class YTHLSProxyLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    let ua: String
    /// Optional compatibility filter applied to master manifests before URI rewriting.
    /// The filter runs only when `allowedVideoCodecs` is set; `maximumVideoHeight` is optional.
    let maximumVideoHeight: Int?
    let allowedVideoCodecs: [String]?
    private let exactFrameRate: Double?
    /// Serves the media segments; nil when AVPlayer loads them itself.
    private let segmentServer: IPv4StreamServer?
    private let lock = NSLock()
    private var _lastMultivariantManifest: String?
    /// The master manifest as handed to AVFoundation (after filtering) — Stats for Nerds
    /// maps the selected variant's bandwidth back to its codec and VIDEO-RANGE.
    var lastMultivariantManifest: String? { lock.withLock { _lastMultivariantManifest } }
    private var activeTasks: [ObjectIdentifier: URLSessionDataTask] = [:]
    private let previewSegments = PreviewSegmentRedirector()

    init(
        ua: String,
        maximumVideoHeight: Int? = nil,
        allowedVideoCodecs: [String]? = nil,
        exactFrameRate: Double? = nil,
        segmentServer: IPv4StreamServer? = nil
    ) {
        self.segmentServer = segmentServer
        self.ua = ua
        self.maximumVideoHeight = maximumVideoHeight
        self.allowedVideoCodecs = allowedVideoCodecs
        self.exactFrameRate = exactFrameRate
    }

    // MARK: AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let proxyURL = loadingRequest.request.url,
            let realURL = proxyURL.realURL
        else {
            proxyLog.error("[HLSProxy] unexpected scheme: \(loadingRequest.request.url?.scheme ?? "nil")")
            return false
        }
        if let segment = ScrubPreviews.segment(of: realURL) {
            previewSegments.redirect(loadingRequest, to: segmentServer?.address(of: segment) ?? segment)
            return true
        }

        var request = URLRequest(url: ScrubPreviews.variant(of: realURL) ?? realURL, timeoutInterval: 30)
        // All googlevideo.com requests (both manifest and segment CDN) need Origin/Referer
        // matching youtube.com so the CDN accepts the cross-origin request.
        let isStreamServer = realURL.host?.contains("googlevideo.com") == true
        request.setHeaders(StreamHeaders(userAgent: ua, fromYouTubePage: isStreamServer))
        // They also carry the shared youtube.com cookies, if any.
        if isStreamServer {
            let cookies = HTTPCookieStorage.shared.cookies(for: URL(string: "https://www.youtube.com")!) ?? []
            if !cookies.isEmpty {
                let cookieHeader = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
                let gvCount = cookies.filter { $0.domain.contains("googlevideo") }.count
                proxyLog.notice(
                    "[HLSProxy] attaching \(cookies.count) cookies (\(gvCount) googlevideo) to segment request")
            }
        }
        proxyLog.notice("[HLSProxy] GET \(realURL.logDescription, privacy: .public)")

        let key = ObjectIdentifier(loadingRequest)
        // Holds the loader until the request is answered: a released loader left AVPlayer
        // waiting for an answer that never came.
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            defer {
                self.lock.lock()
                self.activeTasks.removeValue(forKey: key)
                self.lock.unlock()
            }
            guard !loadingRequest.isCancelled else { return }

            if let error {
                proxyLog.error("[HLSProxy] URLSession error: \(error.localizedDescription)")
                loadingRequest.finishLoading(with: error)
                return
            }

            guard let httpResp = response as? HTTPURLResponse, let data else {
                loadingRequest.finishLoading(with: NSError(domain: "YTHLSProxy", code: -1))
                return
            }

            proxyLog.notice("[HLSProxy] \(realURL.lastPathComponent) HTTP=\(httpResp.statusCode) bytes=\(data.count)")
            // A 4xx/5xx goes to AVPlayer as a URL error (a 403 reaches the 403 recovery), never
            // as a playlist; the body is logged to diagnose CDN rejections (n-challenge, auth, etc.)
            if Self.finishedWithUpstreamError(loadingRequest, response: httpResp, body: data) { return }

            // Segment URLs embed "/playlist/index.m3u8/", so test the MIME type first, then whether
            // the last path component ends in m3u8.
            let mimeTypeLower = (httpResp.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            let isPlaylist =
                mimeTypeLower.contains("mpegurl")
                || realURL.pathExtension.lowercased() == "m3u8"
                || realURL.lastPathComponent.lowercased() == "index.m3u8"
            proxyLog.notice(
                "[HLSProxy] Content-Type=\(httpResp.value(forHTTPHeaderField: "Content-Type") ?? "nil") isPlaylist=\(isPlaylist)"
            )

            var responseData = data
            if isPlaylist {
                if let text = String(data: data, encoding: .utf8) {
                    let rewritten = self.servedPlaylist(text, from: realURL)
                    responseData = rewritten.data(using: .utf8) ?? data
                }
            }

            // Set after computing responseData so contentLength is accurate.
            // contentType must be a UTI, not a MIME type (else -12881).
            if let infoReq = loadingRequest.contentInformationRequest {
                let uti: String
                if isPlaylist {
                    uti = "public.m3u-playlist"
                } else if mimeTypeLower.contains("mp4") || mimeTypeLower.contains("mpeg-4") {
                    // fMP4 segments (YouTube uses video/mp4 for fragmented MP4 HLS)
                    uti = "public.mpeg-4"
                } else {
                    // Default: MPEG-2 TS (video/MP2T)
                    uti = "public.mpeg-2-transport-stream"
                }
                infoReq.contentType = uti
                infoReq.contentLength = Int64(responseData.count)
                infoReq.isByteRangeAccessSupported = false
                proxyLog.notice("[HLSProxy] contentInfo: UTI=\(uti) length=\(responseData.count)")
            }

            loadingRequest.dataRequest?.respond(with: responseData)
            loadingRequest.finishLoading()
        }

        lock.lock()
        activeTasks[key] = task
        lock.unlock()
        task.resume()
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let key = ObjectIdentifier(loadingRequest)
        lock.lock()
        let task = activeTasks.removeValue(forKey: key)
        lock.unlock()
        previewSegments.cancel(loadingRequest)
        task?.cancel()
    }

    // MARK: Playlist rewriting

    /// `playlist` as AVPlayer gets it, with the scrub-preview track in the multivariant one.
    private func servedPlaylist(_ playlist: String, from url: URL) -> String {
        let withPreviews = ScrubPreviews.added(toMultivariant: playlist, scheme: proxyScheme)
        let rewritten = rewritePlaylist(withPreviews, baseURL: url)
        let rerouted = StreamHosts.shared.reroute(playlist: rewritten)
        guard ScrubPreviews.variant(of: url) != nil else {
            return segmentServer?.localized(playlist: rerouted) ?? rerouted
        }
        return ScrubPreviews.keyframePlaylist(fromMedia: rerouted, scheme: proxyScheme)
    }

    /// Rewrites all URI lines in an HLS M3U8 to use our proxy scheme so that
    /// AVPlayer routes segment/sub-playlist requests through this delegate. Internal for tests.
    func rewritePlaylist(_ m3u8: String, baseURL: URL) -> String {
        // Multivariant playlists lack #EXTINF too: their URLs would become fake segments (-12642).
        let isMultivariant = m3u8.contains("#EXT-X-STREAM-INF") || m3u8.contains("#EXT-X-MEDIA:")
        guard isMultivariant else {
            return m3u8.contains("#EXTINF") ? m3u8 : HLSPlaylistRewriting.withSegmentDurations(m3u8)
        }

        var text = exactFrameRate.map { HLSPlaylistRewriting.withFrameRate($0, multivariant: m3u8) } ?? m3u8
        if let allowedVideoCodecs {
            text = filterHLSMasterManifest(
                text,
                maximumHeight: maximumVideoHeight,
                allowedVideoCodecs: allowedVideoCodecs
            )
            proxyLog.notice(
                "[HLSProxy] filtered master to \(allowedVideoCodecs, privacy: .public) <= \(self.maximumVideoHeight.map { "\($0)p" } ?? "any", privacy: .public)"
            )
        }
        let servedManifest = text
        lock.withLock { _lastMultivariantManifest = servedManifest }
        return HLSPlaylistRewriting.withOriginalAudioOnly(
            multivariant: HLSPlaylistRewriting.proxied(multivariant: text, scheme: proxyScheme))
    }
}

extension YTHLSProxyLoader {
    /// Finishes `loadingRequest` with a URL error when `response` is an HTTP error, logging
    /// the start of its body. Returns `false` (and does nothing) for a response to serve.
    fileprivate static func finishedWithUpstreamError(
        _ loadingRequest: AVAssetResourceLoadingRequest, response: HTTPURLResponse, body: Data
    ) -> Bool {
        guard let upstreamError = hlsProxyUpstreamError(statusCode: response.statusCode) else { return false }
        let errBody = String(bytes: body.prefix(300), encoding: .utf8) ?? "<binary>"
        proxyLog.error("[HLSProxy] ERROR body: \(errBody as NSString)")
        loadingRequest.finishLoading(with: upstreamError)
        return true
    }
}
