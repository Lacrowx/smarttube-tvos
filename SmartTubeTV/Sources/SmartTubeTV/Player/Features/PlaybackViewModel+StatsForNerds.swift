import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Stats for Nerds

extension PlaybackViewModel {

    public func toggleStatsForNerds() {
        statsForNerdsVisible.toggle()
        if statsForNerdsVisible { updateStatsSnapshot() }
    }

    /// The playing HLS variant, e.g. `vp09.02 · PQ · 3840x2160`, or `—`. The access log's
    /// `indicatedBitrate` is that variant's `BANDWIDTH` in the multivariant playlist we served.
    private func selectedHLSVariantText(logEvent: AVPlayerItemAccessLogEvent?) -> String {
        guard let logEvent,
            let playlist = (session.stream?.helper as? InMemoryPlaylistLoader)?.multivariantPlaylist
                ?? session.stream?.hls?.servedPlaylist,
            let variant = hlsVariant(forBandwidth: logEvent.indicatedBitrate, inMultivariant: playlist)
        else { return "—" }
        return variant.displayText
    }

    /// The audio file played beside the video's, e.g. `ec-3 · 6 ch`; empty when the stream has its own.
    private var playingAudioText: String {
        guard let format = session.stream?.audio else { return "" }
        let codec = Self.extractCodec(from: format.mimeType)
        return format.audioChannels.map { "\(codec) · \($0) ch" } ?? codec
    }

    private static func resolutionText(_ size: CGSize) -> String {
        size.width > 0 && size.height > 0 ? "\(Int(size.width))×\(Int(size.height))" : "—"
    }

    func updateStatsSnapshot() {
        guard let item = player.currentItem else {
            statsSnapshot = .empty
            return
        }
        let logEvent = item.accessLog()?.events.last
        let videoId = playerInfo?.video.id ?? currentVideo?.id ?? ""

        // presentationSize is ground truth; selectedFormat showed 256x144 while 640x360 decoded.
        let res = Self.resolutionText(item.presentationSize)

        let fps = selectedFormat?.fps ?? 0

        // Prefer the selected format's codec; else HLS, DASH, first format.
        let codec: String
        if let fmt = selectedFormat {
            codec = Self.extractCodec(from: fmt.mimeType)
        } else if playerInfo?.hlsURL != nil {
            codec = "HLS"
        } else if playerInfo?.dashURL != nil {
            codec = "DASH"
        } else if let fmt = playerInfo?.formats.first {
            codec = Self.extractCodec(from: fmt.mimeType)
        } else {
            codec = "—"
        }

        let nominalBitrate: String
        if let br = selectedFormat?.bitrate, br > 0 {
            nominalBitrate = Self.formatBitrate(br)
        } else if playerInfo?.hlsURL != nil || playerInfo?.dashURL != nil {
            nominalBitrate = "Adaptive"
        } else if let br = playerInfo?.formats.first?.bitrate, br > 0 {
            nominalBitrate = Self.formatBitrate(br)
        } else {
            nominalBitrate = "—"
        }

        let observedBitrate: String
        if let br = logEvent?.observedBitrate, br > 0 {
            observedBitrate = Self.formatBitrate(Int(br))
        } else {
            observedBitrate = "—"
        }

        let videoStream = selectedHLSVariantText(logEvent: logEvent)

        let droppedFrames = logEvent.map { $0.numberOfDroppedVideoFrames } ?? 0
        let stalls = logEvent.map { $0.numberOfStalls } ?? 0

        let resSource = selectedFormat != nil ? "selectedFormat(\(selectedFormat!.qualityLabel))" : "presentationSize"
        // Log at notice level only when something meaningful changed; the 0.5 s ticks
        // would otherwise flood the log and bury the load, quality-switch and error lines.
        let prevSnap = statsSnapshot
        let codecChanged = codec != prevSnap.codec && prevSnap.codec != "—"
        let resChanged = res != prevSnap.displayResolution && prevSnap.displayResolution != "—"
        let isFirstSnap = prevSnap.videoId != videoId
        if isFirstSnap || codecChanged || resChanged || videoStream != prevSnap.videoStream {
            playerLog.notice(
                "[stats] snapshot — res=\(res) codec=\(codec) stream=\(videoStream) source=\(resSource)\(codecChanged ? " ⚠️codec-changed" : "")\(resChanged ? " ⚠️res-changed" : "")"
            )
        } else {
            playerLog.debug("[stats] snapshot — res=\(res) codec=\(codec) source=\(resSource)")
        }

        statsSnapshot = StatsForNerdsSnapshot(
            videoId: videoId,
            displayResolution: res,
            fps: fps,
            codec: codec,
            videoStream: videoStream,
            audio: playingAudioText,
            nominalBitrate: nominalBitrate,
            observedBitrate: observedBitrate,
            droppedFrames: droppedFrames,
            stalls: stalls,
            pendingQualityLabel: session.quality.pendingQualityLabel,
            timeToPlayMs: session.startLatency.toPlayMs,
            timeToHighQualityMs: session.startLatency.toHighQualityMs,
            cacheStatus: session.startLatency.cacheStatus,
            streamURL: session.playingStreamURL.map {
                let host = $0.host ?? ""
                let components = $0.pathComponents.filter { $0 != "/" }.prefix(3)
                let path = components.isEmpty ? "" : "/" + components.joined(separator: "/")
                return host + path
            } ?? "—",
            streamType: route?.description ?? "unknown",
            blockedNetworkRoute: blockedNetworkRoute?.label ?? ""
        )
    }

    static func extractCodec(from mimeType: String) -> String {
        if mimeType.contains("mpegURL") || mimeType.contains("m3u8") { return "HLS" }
        if let range = mimeType.range(of: #"codecs="([^"]+)""#, options: .regularExpression) {
            let matched = String(mimeType[range])
            if let valueRange = matched.range(of: #"(?<==)[^"]+"#, options: .regularExpression) {
                let codecs = String(matched[valueRange])
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                let first =
                    codecs.components(separatedBy: ",").first?
                    .trimmingCharacters(in: .whitespaces) ?? codecs
                return first.components(separatedBy: ".").first ?? first
            }
        }
        if mimeType.contains("mp4") { return "mp4" }
        if mimeType.contains("webm") { return "webm" }
        return mimeType.isEmpty ? "—" : mimeType
    }

    static func formatBitrate(_ bps: Int) -> String {
        if bps >= 1_000_000 { return String(format: "%.1f Mbps", Double(bps) / 1_000_000) }
        if bps >= 1_000 { return String(format: "%.0f kbps", Double(bps) / 1_000) }
        return "\(bps) bps"
    }
}

// MARK: - StatsForNerdsSnapshot

/// Snapshot of playback diagnostics for the "Stats for Nerds" overlay.
public struct StatsForNerdsSnapshot: Sendable {
    public var videoId: String
    public var displayResolution: String
    public var fps: Int
    public var codec: String
    /// Selected HLS variant, e.g. `vp09.02 · PQ · 3840x2160`; `—` when unknown.
    public var videoStream: String
    /// The audio file played beside the video's, e.g. `ec-3 · 6 ch`; empty for a stream with its own audio.
    public var audio: String
    public var nominalBitrate: String
    public var observedBitrate: String
    public var droppedFrames: Int
    public var stalls: Int
    /// Quality label most recently selected by the user — persists after CDN failures
    /// so Stats for Nerds can show user intent vs actual delivery.
    public var pendingQualityLabel: String
    /// Elapsed ms from `load()` to the first `readyToPlay` (low-quality fast-start frame). 0 = not yet measured.
    public var timeToPlayMs: Int
    /// Elapsed ms from `load()` to the quality-ramp task firing (readyToPlay +
    /// `PlaybackTuning.fastStartRampDelay`). 0 = not yet measured.
    public var timeToHighQualityMs: Int
    /// Cache hit/miss summary at load time (e.g. "pi:HIT").
    public var cacheStatus: String
    /// Host + path of the stream URL handed to AVPlayer (no query string). Empty when not yet loaded.
    public var streamURL: String
    /// Which loading path produced the current stream (e.g. "primaryHLS", "primaryDirect").
    public var streamType: String
    /// The route after a bot check (`BlockedNetworkRoute.label`); empty otherwise.
    public var blockedNetworkRoute: String

    public static let empty = StatsForNerdsSnapshot(
        videoId: "",
        displayResolution: "",
        fps: 0,
        codec: "",
        videoStream: "",
        audio: "",
        nominalBitrate: "",
        observedBitrate: "",
        droppedFrames: 0,
        stalls: 0,
        pendingQualityLabel: "",
        timeToPlayMs: 0,
        timeToHighQualityMs: 0,
        cacheStatus: "",
        streamURL: "",
        streamType: "",
        blockedNetworkRoute: ""
    )
}
