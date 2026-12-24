import AVFoundation
import SmartTubeCore

// MARK: - Recovering from a connection stuck slow
//
// Now and then YouTube slows one connection to a crawl for minutes, and a 4K video drops to
// 480p although the internet is fine. AVPlayer keeps using that connection, even across
// reloads, so this reloads the video from the other server its URLs name (`StreamHosts`),
// but only once a test download from there has proved faster.
//
// A SABR stream needs no reload: its next segment comes over a new connection, and from the
// other server when the new connection is slow as well.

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
    /// A SABR stream already goes over a new connection, so the next remedy is the other server.
    var hasNewConnection = false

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
        guard isPlaying, watchesConnectionSpeed, let video = currentVideo, let item = player.currentItem,
            connectionWatch.isDue(item: ObjectIdentifier(item), videoId: video.id, now: now),
            let events = item.accessLog()?.events
        else { return }
        let playingBitrate = events.last?.indicatedBitrate ?? 0
        let transferred =
            session.stream?.helper?.transferred
            ?? Transferred(
                bytes: events.reduce(0) { $0 + max(0, $1.numberOfBytesTransferred) },
                seconds: events.reduce(0) { $0 + max(0, $1.transferDuration) })
        let reading = ThroughputDropDetector.Reading(
            bytes: transferred.bytes, transferSeconds: transferred.seconds, playingBitrate: playingBitrate)
        recoverIfStuckSlow(after: reading, of: item, for: session, now: now)
    }

    /// Only the VP9/AV1/H.264 streams up to 4K, also those a local server passes on (as the bytes arrive, so the
    /// item's speed is still the connection's, or `StreamHelper.transferred` has it); of live streams only those that
    /// go on without a reload.
    var watchesConnectionSpeed: Bool {
        playsSABR(session)
            || (playsSeparateFiles(session) || session.stream?.hls?.servedPlaylist != nil)
                && playerInfo?.video.isLive != true
    }

    private func playsSeparateFiles(_ load: PlaybackSession) -> Bool {
        load.route?.isAV1 == true || load.route?.isLocallyServed == true
    }

    private func playsSABR(_ load: PlaybackSession) -> Bool {
        if case .sabr = load.route?.stream { return true }
        return false
    }

    /// Reloads the load's video when its `item`'s next `reading` shows that the connection got stuck.
    func recoverIfStuckSlow(
        after reading: ThroughputDropDetector.Reading, of item: AVPlayerItem, for load: PlaybackSession, now: Date
    ) {
        guard connectionWatch.detector.isStuckSlow(after: reading) else { return }
        let isSABR = playsSABR(load)
        if isSABR, !connectionWatch.hasNewConnection {
            connectionWatch.hasNewConnection = true
            load.logStep("[recovery] \(load.video.id) stuck slow — going on over a new connection")
            environment.http.renewSABRConnection(overIPv4: load.stream?.loadsOverIPv4 == true)
            return
        }
        connectionWatch.attempts += 1
        connectionWatch.lastAttempt = now
        guard !isSABR else { return leaveSlowServer(of: load) }
        // Cancelled like any other retry when another video loads or the player closes.
        load.run(.retry) { await self.reloadFromMirror(for: load, item: item) }
    }

    /// The SABR stream's next segment comes from the other server.
    private func leaveSlowServer(of load: PlaybackSession) {
        connectionWatch.hasNewConnection = false
        guard let stream = load.stream?.info.sabr, let host = stream.url.host() else { return }
        StreamHosts.shared.markSlow(host)
        stream.move(to: StreamHosts.shared.reroute(stream.url))
        load.logStep("[recovery] \(load.video.id) still slow — \(host) → \(stream.url.host() ?? "?")")
        environment.http.renewSABRConnection(overIPv4: load.stream?.loadsOverIPv4 == true)
    }

    private func reloadFromMirror(for load: PlaybackSession, item: AVPlayerItem) async {
        let slowSpeed = connectionWatch.detector.speed
        let bestBitrate = connectionWatch.detector.bestBitrate
        load.logStep(
            "[recovery] \(load.video.id) stuck at \(Int(slowSpeed / 1000)) kbit/s, had \(Int(bestBitrate / 1000)) kbit/s video"
        )
        guard let url = await currentStreamFileURL(of: load), let host = url.host(),
            let mirror = StreamHosts.mirror(of: url)
        else {
            load.logStep("[recovery] no other server for \(load.video.id)")
            return
        }
        let speed = await Self.downloadSpeed(
            of: mirror, over: load.stream?.loadsOverIPv4 == true ? .freshIPv4 : .fresh, in: environment)
        guard speed > max(bestBitrate, slowSpeed * 2) else {
            load.logStep("[recovery] \(mirror.host() ?? "?") isn't faster: \(Int(speed / 1000)) kbit/s")
            return
        }
        guard !Task.isCancelled, load.isPlaying, player.currentItem === item else { return }
        load.logStep("[recovery] \(host) → \(mirror.host() ?? "?") at \(Int(speed / 1000)) kbit/s")
        StreamHosts.shared.markSlow(host)
        load.savedPositionToRestore = load.currentTime
        load.startLatency.startedAt = Date()
        // Keeps the position while the new item isn't ready.
        let hold = beginPositionHold()
        defer { load.endPositionHold(hold) }
        if await tryTVPreferredCodecPlayback(for: load) { return }
        await reloadInPlace(for: load)
    }

    /// A media file of the stream playing now, on the server it comes from.
    private func currentStreamFileURL(of load: PlaybackSession) async -> URL? {
        if playsSeparateFiles(load) { return load.lastAttemptedStreamURL.map { StreamHosts.shared.reroute($0) } }
        guard let variant = load.quality.hlsVariantURLs.max(by: { $0.key < $1.key })?.value else { return nil }
        var request = URLRequest(url: variant, timeoutInterval: 8)
        request.setHeaders(StreamHeaders(userAgent: InnerTubeClients.VisionOS.userAgent))
        guard let (data, _) = try? await environment.http.data(for: request, over: .shared) else { return nil }
        let lines = String(bytes: data, encoding: .utf8)?.split(whereSeparator: \.isNewline) ?? []
        let segments = lines.filter { $0.hasPrefix("https://") }
        // One from the middle: an intro's can be too small to time.
        guard !segments.isEmpty, let url = URL(string: String(segments[segments.count / 2])) else { return nil }
        return StreamHosts.shared.reroute(url)
    }

    /// Bits per second of a test download of up to 4 MB, 0 when it fails.
    nonisolated private static func downloadSpeed(
        of url: URL, over connections: MediaConnections, in environment: PlaybackEnvironment
    ) async -> Double {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setHeaders(StreamHeaders(userAgent: InnerTubeClients.VisionOS.userAgent))
        request.setValue("bytes=0-4194303", forHTTPHeaderField: "Range")
        let start = environment.clock.now()
        guard let (data, response) = try? await environment.http.data(for: request, over: connections),
            let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode)
        else { return 0 }
        let elapsed = start.duration(to: environment.clock.now()) / .seconds(1)
        return elapsed > 0 ? Double(data.count) * 8 / elapsed : 0
    }
}
