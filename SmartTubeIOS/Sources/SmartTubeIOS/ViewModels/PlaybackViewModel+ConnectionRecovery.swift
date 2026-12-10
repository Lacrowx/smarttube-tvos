import AVFoundation
import SmartTubeIOSCore
import os

private let recoveryLog = CrashlyticsLogger(category: "ConnectionRecovery")

// MARK: - Recovering from a connection stuck slow
//
// Now and then YouTube slows one connection to a crawl for minutes, and a 4K video drops to
// 480p although the internet is fine. AVPlayer keeps using that connection, even across
// reloads, so this reloads the video from the other server its URLs name (`StreamHosts`),
// but only once a test download from there has proved faster.

/// The current item's speed readings, and the reloads tried for its video.
struct ConnectionWatch {
    static let maximumAttempts = 2
    /// Least time between two attempts for one video.
    static let retryAfter: TimeInterval = 3 * 60

    var detector = ThroughputDropDetector()
    var item: ObjectIdentifier?
    var videoId: String?
    var nextReading = Date.distantPast
    var attempts = 0
    var lastAttempt = Date.distantPast

    /// Whether a reading is due; starts over for a new item or video.
    mutating func isDue(item newItem: ObjectIdentifier, videoId newVideoId: String, now: Date) -> Bool {
        if videoId != newVideoId { self = ConnectionWatch(videoId: newVideoId) }
        if item != newItem {
            item = newItem
            detector = ThroughputDropDetector()
        }
        guard now >= nextReading, now.timeIntervalSince(lastAttempt) >= Self.retryAfter,
            attempts < Self.maximumAttempts
        else { return false }
        nextReading = now.addingTimeInterval(ThroughputDropDetector.interval)
        return true
    }
}

extension PlaybackViewModel {
    /// Called on every time-observer tick: takes a speed reading when one is due and reloads
    /// the video when its connection got stuck.
    func watchConnectionSpeed(now: Date = Date()) {
        // Only the VP9/AV1/H.264 streams up to 4K; not the local server, live streams or a pause.
        guard isPlaying, webMRemuxServer == nil,
            av1PlaylistLoader != nil || qualityManager.currentHLSMultivariantManifest != nil,
            let video = currentVideo, playerInfo?.video.isLive != true, let item = player.currentItem,
            connectionWatch.isDue(item: ObjectIdentifier(item), videoId: video.id, now: now),
            let events = item.accessLog()?.events
        else { return }
        let reading = ThroughputDropDetector.Reading(
            bytes: events.reduce(0) { $0 + max(0, $1.numberOfBytesTransferred) },
            transferSeconds: events.reduce(0) { $0 + max(0, $1.transferDuration) },
            playingBitrate: events.last?.indicatedBitrate ?? 0)
        guard connectionWatch.detector.isStuckSlow(after: reading) else { return }
        connectionWatch.attempts += 1
        connectionWatch.lastAttempt = now
        // Cancelled like any other retry when another video loads or the player closes.
        exhaustiveRetryTask?.cancel()
        exhaustiveRetryTask = Task { await reloadFromMirror(video: video, item: item) }
    }

    private func reloadFromMirror(video: Video, item: AVPlayerItem) async {
        let slowSpeed = connectionWatch.detector.speed
        let bestBitrate = connectionWatch.detector.bestBitrate
        recoveryLog.notice(
            "[recovery] \(video.id) stuck at \(Int(slowSpeed / 1000)) kbit/s, had \(Int(bestBitrate / 1000)) kbit/s video"
        )
        guard let url = await currentStreamFileURL(), let host = url.host(), let mirror = StreamHosts.mirror(of: url)
        else {
            recoveryLog.notice("[recovery] no other server for \(video.id)")
            return
        }
        let speed = await Self.downloadSpeed(of: mirror)
        guard speed > max(bestBitrate, slowSpeed * 2) else {
            recoveryLog.notice("[recovery] \(mirror.host() ?? "?") isn't faster: \(Int(speed / 1000)) kbit/s")
            return
        }
        guard !Task.isCancelled, isPlaying, player.currentItem === item else { return }
        recoveryLog.notice("[recovery] \(host) → \(mirror.host() ?? "?") at \(Int(speed / 1000)) kbit/s")
        StreamHosts.shared.markSlow(host)
        savedPositionToRestore = currentTime
        videoLoadStartedAt = Date()
        // Keeps the position while the new item isn't ready.
        isQualityChangePending = true
        defer { isQualityChangePending = false }
        #if os(tvOS)
        if await tryTVPreferredCodecPlayback(video: video) { return }
        #endif
        guard !Task.isCancelled else { return }
        await reloadInPlace(video: video, originalError: nil)
    }

    /// A media file of the stream playing now, on the server it comes from.
    private func currentStreamFileURL() async -> URL? {
        if av1PlaylistLoader != nil { return lastAttemptedStreamURL.map { StreamHosts.shared.reroute($0) } }
        guard let variant = hlsVariantURLs.max(by: { $0.key < $1.key })?.value else { return nil }
        var request = URLRequest(url: variant, timeoutInterval: 8)
        request.setValue(InnerTubeClients.VisionOS.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        let lines = String(bytes: data, encoding: .utf8)?.split(whereSeparator: \.isNewline) ?? []
        let segments = lines.filter { $0.hasPrefix("https://") }
        // One from the middle: an intro's can be too small to time.
        guard !segments.isEmpty, let url = URL(string: String(segments[segments.count / 2])) else { return nil }
        return StreamHosts.shared.reroute(url)
    }

    /// Bits per second of a test download of up to 4 MB, 0 when it fails.
    nonisolated private static func downloadSpeed(of url: URL) async -> Double {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(InnerTubeClients.VisionOS.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=0-4194303", forHTTPHeaderField: "Range")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let start = ContinuousClock.now
        guard let (data, response) = try? await session.data(for: request),
            let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode)
        else { return 0 }
        let elapsed = start.duration(to: .now) / .seconds(1)
        return elapsed > 0 ? Double(data.count) * 8 / elapsed : 0
    }
}
