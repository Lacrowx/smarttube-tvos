/// Serves the HLS playlists of the native HLS path through URLSession so they are fetched
/// with the playback User-Agent and the youtube.com origin, which
/// AVURLAssetHTTPHeaderFieldsKey does not reliably pass through CoreMedia's HLS stack.
/// On the way it filters the multivariant playlist to the allowed codecs and height, keeps
/// the original-audio variants, adds the scrub-preview track and fills in missing segment
/// durations. Media segments are not proxied: AVPlayer fetches them itself, the preview track's
/// once their turn comes (`ScrubPreviews`).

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
    private let lock = NSLock()
    private var _lastMultivariantManifest: String?
    /// The master manifest as handed to AVFoundation (after filtering) — Stats for Nerds
    /// maps the selected variant's bandwidth back to its codec and VIDEO-RANGE.
    var lastMultivariantManifest: String? { lock.withLock { _lastMultivariantManifest } }
    private var activeTasks: [ObjectIdentifier: URLSessionDataTask] = [:]
    private var previewPacer = RequestPacer<ObjectIdentifier>(interval: ScrubPreviews.segmentInterval)
    private var waitingPreviewSegments: [ObjectIdentifier: (request: AVAssetResourceLoadingRequest, url: URL)] = [:]
    private var pacingPreviewSegments: Task<Void, Never>?

    init(
        ua: String,
        maximumVideoHeight: Int? = nil,
        allowedVideoCodecs: [String]? = nil
    ) {
        self.ua = ua
        self.maximumVideoHeight = maximumVideoHeight
        self.allowedVideoCodecs = allowedVideoCodecs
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
            waitForTurn(loadingRequest, segment: segment)
            return true
        }

        var request = URLRequest(url: ScrubPreviews.variant(of: realURL) ?? realURL, timeoutInterval: 30)
        request.setValue(ua, forHTTPHeaderField: "User-Agent")
        // All googlevideo.com requests (both manifest and segment CDN) need Origin/Referer
        // matching youtube.com so the CDN accepts the cross-origin request.
        if let host = realURL.host, host.contains("googlevideo.com") {
            request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
            request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
        }
        // googlevideo.com requests also carry the shared youtube.com cookies, if any.
        if let host = realURL.host, host.contains("googlevideo.com") {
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
        waitingPreviewSegments.removeValue(forKey: key)
        previewPacer.remove(key)
        lock.unlock()
        task?.cancel()
    }

    // MARK: Preview segments

    private func waitForTurn(_ loadingRequest: AVAssetResourceLoadingRequest, segment: URL) {
        let key = ObjectIdentifier(loadingRequest)
        lock.withLock {
            waitingPreviewSegments[key] = (loadingRequest, segment)
            previewPacer.add(key)
            if pacingPreviewSegments == nil {
                pacingPreviewSegments = Task { [self] in await startPreviewSegmentsInTurn() }
            }
        }
    }

    /// Lets AVPlayer fetch each waiting preview segment in its turn, by redirecting it there.
    private func startPreviewSegmentsInTurn() async {
        while true {
            let (turn, waiting) = lock.withLock {
                let turn = previewPacer.next(now: Date())
                switch turn {
                case .start(let key): return (turn, waitingPreviewSegments.removeValue(forKey: key))
                case .idle: pacingPreviewSegments = nil
                case .wait: break
                }
                return (turn, nil)
            }
            switch turn {
            case .idle: return
            case .wait(let seconds): try? await Task.sleep(for: .seconds(seconds))
            case .start:
                guard let waiting, !waiting.request.isCancelled else { continue }
                waiting.request.redirect = URLRequest(url: waiting.url)
                waiting.request.response = HTTPURLResponse(
                    url: waiting.url, statusCode: 302, httpVersion: nil,
                    headerFields: ["Location": waiting.url.absoluteString])
                waiting.request.finishLoading()
            }
        }
    }

    // MARK: Playlist rewriting

    /// `playlist` as AVPlayer gets it, with the scrub-preview track in the multivariant one.
    private func servedPlaylist(_ playlist: String, from url: URL) -> String {
        let withPreviews = ScrubPreviews.added(toMultivariant: playlist, scheme: proxyScheme)
        let rewritten = rewritePlaylist(withPreviews, baseURL: url)
        let rerouted = StreamHosts.shared.reroute(playlist: rewritten)
        guard ScrubPreviews.variant(of: url) != nil else { return rerouted }
        return ScrubPreviews.keyframePlaylist(fromMedia: rerouted, scheme: proxyScheme)
    }

    /// Rewrites all URI lines in an HLS M3U8 to use our proxy scheme so that
    /// AVPlayer routes segment/sub-playlist requests through this delegate. Internal for tests.
    func rewritePlaylist(_ m3u8: String, baseURL: URL) -> String {
        var text = m3u8

        // Per-quality playlists sometimes lack #EXTINF (AVPlayer: -12881): rebuild durations from /len/{ms}/.
        // Not for masters, which also lack #EXTINF: their URLs would become fake segments (-12642).
        let isMasterManifest = text.contains("#EXT-X-STREAM-INF") || text.contains("#EXT-X-MEDIA:")
        if isMasterManifest, let allowedVideoCodecs {
            text = filterHLSMasterManifest(
                text,
                maximumHeight: maximumVideoHeight,
                allowedVideoCodecs: allowedVideoCodecs
            )
            proxyLog.notice(
                "[HLSProxy] filtered master to \(allowedVideoCodecs, privacy: .public) <= \(self.maximumVideoHeight.map { "\($0)p" } ?? "any", privacy: .public)"
            )
        }
        if isMasterManifest {
            let servedManifest = text
            lock.withLock { _lastMultivariantManifest = servedManifest }
        }
        if !text.contains("#EXTINF") && !isMasterManifest {
            let rawLines = text.components(separatedBy: "\n")
            var fixedLines: [String] = []
            var maxDurationSecs: Double = 4.0
            var segmentCount = 0
            var hasEndlist = false

            for rawLine in rawLines {
                let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed == "#EXTM3U" {
                    fixedLines.append(rawLine)
                    fixedLines.append("__TARGETDURATION_PLACEHOLDER__")
                    fixedLines.append("#EXT-X-VERSION:3")
                    fixedLines.append("#EXT-X-MEDIA-SEQUENCE:0")
                    fixedLines.append("#EXT-X-ALLOW-CACHE:NO")
                } else if trimmed.isEmpty || trimmed.hasPrefix("#") {
                    if trimmed == "#EXT-X-ENDLIST" { hasEndlist = true }
                    fixedLines.append(rawLine)
                } else {
                    var durationSecs: Double = 4.0
                    if let lenStart = trimmed.range(of: "/len/") {
                        let after = trimmed[lenStart.upperBound...]
                        if let lenEnd = after.firstIndex(of: "/") {
                            let msString = String(after[after.startIndex..<lenEnd])
                            if let ms = Double(msString), ms > 0 {
                                durationSecs = ms / 1000.0
                            }
                        }
                    }
                    maxDurationSecs = max(maxDurationSecs, durationSecs)
                    fixedLines.append("#EXTINF:\(String(format: "%.6f", durationSecs)),")
                    fixedLines.append(rawLine)
                    segmentCount += 1
                }
            }

            if !hasEndlist {
                fixedLines.append("#EXT-X-ENDLIST")
            }

            let targetDurationTag = "#EXT-X-TARGETDURATION:\(Int(ceil(maxDurationSecs)))"
            let result =
                fixedLines
                .map { $0 == "__TARGETDURATION_PLACEHOLDER__" ? targetDurationTag : $0 }
                .joined(separator: "\n")
            text = result
            proxyLog.notice(
                "[HLSProxy] synthesized #EXTINF for \(segmentCount) segments; targetDuration=\(Int(ceil(maxDurationSecs)))s"
            )
        }

        // Master manifests: audio rendition and variant playlists must go through this proxy, which sends the
        // desktop-Safari User-Agent. AVFoundation's own User-Agent is rejected by manifest.googlevideo.com,
        // which leaves loadMediaSelectionGroup empty and the audio language selector missing.
        // Segment URLs inside rendition playlists stay https:// and are served natively by AVPlayer
        // (binary media data can't be routed through AVAssetResourceLoaderDelegate without -12881).
        if isMasterManifest {
            let lines = text.components(separatedBy: "\n")
            if let sample = lines.first(where: { $0.hasPrefix("#EXT-X-MEDIA:") && $0.contains("TYPE=AUDIO") }) {
                proxyLog.notice("[HLSProxy] first AUDIO EXT-X-MEDIA sample: \(sample.prefix(300))")
            }
            var audioGroupCount = 0
            var variantCount = 0
            let rewrittenLines: [String] = lines.map { line in
                guard line.hasPrefix("#EXT-X-MEDIA:") || !line.hasPrefix("#") else { return line }
                if line.hasPrefix("#EXT-X-MEDIA:") {
                    if line.contains("URI=\"https://") {
                        audioGroupCount += 1
                        return line.replacingOccurrences(of: "URI=\"https://", with: "URI=\"\(proxyScheme)://")
                    } else if line.contains("URI=https://") {
                        audioGroupCount += 1
                        return line.replacingOccurrences(of: "URI=https://", with: "URI=\(proxyScheme)://")
                    }
                    return line
                }
                // Variant playlists go through the proxy for the desktop-Safari UA; the native UA gets 403.
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty && trimmed.hasPrefix("https://") {
                    variantCount += 1
                    return trimmed.replacingOccurrences(of: "https://", with: "\(proxyScheme)://")
                }
                return line
            }
            if audioGroupCount > 0 || variantCount > 0 {
                proxyLog.notice(
                    "[HLSProxy] rewrote \(audioGroupCount) #EXT-X-MEDIA + \(variantCount) variant URIs to \(proxyScheme)://"
                )
                text = rewrittenLines.joined(separator: "\n")
            } else {
                let extMediaCount = lines.filter { $0.hasPrefix("#EXT-X-MEDIA:") }.count
                proxyLog.notice(
                    "[HLSProxy] 0 #EXT-X-MEDIA URIs rewritten; total EXT-X-MEDIA lines=\(extMediaCount); checking YT-EXT-AUDIO-CONTENT-ID variants"
                )
            }

            // Step 3: Keep only the original-audio #EXT-X-STREAM-INF variants (those without
            // YT-EXT-AUDIO-CONTENT-ID); dubbed variants are dropped.
            // IMPORTANT: use the CURRENT `text` (after Step 2 URL rewrites), not the original
            // `lines` variable. If we iterated `lines` here, Step 2's ytwebhls:// rewrites would
            // be overwritten with the original https:// URLs — AVFoundation would bypass the proxy.
            let currentLines = text.components(separatedBy: "\n")
            let hasVariants = currentLines.contains {
                $0.trimmingCharacters(in: .whitespaces).hasPrefix("#EXT-X-STREAM-INF:")
            }
            if hasVariants {
                var filteredLines: [String] = []
                var pendingKeep: Bool?
                var keptVariantCount = 0

                for line in currentLines {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("#EXT-X-STREAM-INF:") {
                        pendingKeep = !trimmed.contains("YT-EXT-AUDIO-CONTENT-ID=")
                        if pendingKeep == true { filteredLines.append(line) }
                    } else if let keep = pendingKeep, !trimmed.isEmpty, !trimmed.hasPrefix("#") {
                        if keep {
                            filteredLines.append(line)
                            keptVariantCount += 1
                        }
                        pendingKeep = nil
                    } else {
                        filteredLines.append(line)
                    }
                }

                if keptVariantCount > 0 {
                    proxyLog.notice(
                        "[HLSProxy] language filter: lang=original kept \(keptVariantCount) variant(s)")
                    text = filteredLines.joined(separator: "\n")
                } else {
                    // No variants matched — serve unfiltered manifest so AVPlayer can always load.
                    proxyLog.notice(
                        "[HLSProxy] language filter: lang=original matched 0 variants — serving unfiltered manifest"
                    )
                }
            }
        }

        return text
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
