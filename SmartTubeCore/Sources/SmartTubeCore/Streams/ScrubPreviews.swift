import Foundation

/// Preview pictures while scrubbing. AVPlayer takes them from an HLS keyframe playlist, which
/// YouTube's manifests don't have. Each of its segments starts with a keyframe, so the playlist
/// of a small variant, marked as keyframes only, does the job. So do the fragments of a small
/// MP4 file, for the playlists the app builds itself (`DASHToHLS`).
///
/// AVPlayer asks for about a hundred of its segments at once. YouTube refuses every URL of a
/// `/player` response, for good, once they get about 100 requests within a second (tested
/// 2026-12-15), so the segments go through the app, which lets one start per `segmentInterval`.
public enum ScrubPreviews {
    /// The tallest variant used: larger ones load too slowly to keep up with scrubbing.
    static let maximumHeight = 240
    /// Leaves most of YouTube's request allowance to the video and audio.
    public static let segmentInterval: TimeInterval = 0.125
    /// Query that marks a variant's playlist URL as the one for previews.
    private static let marker = "scrub-previews"
    /// Query that marks a preview segment's URL.
    private static let segmentMarker = "scrub-preview-segment"

    /// `multivariant` with a keyframe track made from its best small H.264 variant (every Apple TV
    /// decodes those). `scheme` is the one the playlist is requested with.
    public static func added(toMultivariant multivariant: String, scheme: String) -> String {
        guard !multivariant.contains("yt_live_broadcast") else { return multivariant }
        var lines = multivariant.components(separatedBy: "\n")
        var best: (height: Int, tag: String)?
        for (line, next) in zip(lines, lines.dropFirst()) {
            guard let match = line.firstMatch(of: /#EXT-X-STREAM-INF:.*CODECS="(avc1[^,"]*)/),
                let bandwidth = line.firstMatch(of: /[:,]BANDWIDTH=(\d+)/),
                let size = line.firstMatch(of: /RESOLUTION=(\d+x(\d+))/), let height = Int(size.2),
                height <= maximumHeight, height > best?.height ?? 0, next.hasPrefix("https://")
            else { continue }
            let uri = scheme + next.trimmingCharacters(in: .whitespaces).dropFirst("https".count) + "?" + marker
            best = (
                height,
                "#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=\(bandwidth.1),CODECS=\"\(match.1)\",RESOLUTION=\(size.1),URI=\"\(uri)\""
            )
        }
        guard let best else { return multivariant }
        lines.insert(best.tag, at: 1)
        return lines.joined(separator: "\n")
    }

    /// The variant playlist a preview playlist URL is made from, or nil for any other URL.
    public static func variant(of url: URL) -> URL? {
        guard url.query() == marker else { return nil }
        return URL(string: String(url.absoluteString.dropLast(marker.count + 1)))
    }

    /// The segment a preview segment URL stands for, or nil for any other URL.
    public static func segment(of url: URL) -> URL? {
        let address = url.absoluteString
        guard address.hasSuffix("?" + segmentMarker) || address.hasSuffix("&" + segmentMarker) else { return nil }
        return URL(string: String(address.dropLast(segmentMarker.count + 1)))
    }

    /// The file to make the previews of an app-built playlist from: the best small H.264 one.
    /// - Parameter needsAddress: false for the files of a `SABRStream`.
    public static func source(among formats: [VideoFormat], needsAddress: Bool = true) -> VideoFormat? {
        formats.filter {
            $0.mimeType.hasPrefix("video/mp4") && $0.mimeType.contains("\"avc1") && !$0.mimeType.contains(", ")
                && ($0.url != nil || !needsAddress) && $0.nominalHeight <= maximumHeight
        }
        .max { ($0.height, $0.bitrate ?? 0) < ($1.height, $1.bitrate ?? 0) }
    }

    /// The keyframe playlist of one MP4 file, with its fragments requested with `scheme`. The
    /// range is part of each URL, so that a redirect to it keeps it.
    public static func keyframePlaylist(url: URL, index: DASHSegmentIndex, scheme: String) -> String {
        let file = url.absoluteString
        let segment = scheme + file.dropFirst("https".count)
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-TARGETDURATION:\(DASHToHLS.targetDuration(index.segments.map(\.duration)))",
            "#EXT-X-PLAYLIST-TYPE:VOD",
            "#EXT-X-I-FRAMES-ONLY",
            "#EXT-X-MAP:URI=\"\(file)\",BYTERANGE=\"\(index.initLength)@0\"",
        ]
        for part in index.segments {
            lines.append("#EXTINF:\(DASHToHLS.fixedPoint5(part.duration)),")
            lines.append("\(segment)&range=\(part.offset)-\(part.offset + part.length - 1)&\(segmentMarker)")
        }
        return (lines + ["#EXT-X-ENDLIST"]).joined(separator: "\n") + "\n"
    }

    /// A variant's playlist marked as keyframes only, which takes at least HLS version 4, with
    /// its segments requested with `scheme`.
    public static func keyframePlaylist(fromMedia playlist: String, scheme: String) -> String {
        playlist.components(separatedBy: "\n").flatMap { line -> [String] in
            if line.hasPrefix("https://") {
                return [scheme + line.dropFirst("https".count) + "?" + segmentMarker]
            }
            guard line.hasPrefix("#EXT-X-VERSION:"), let version = Int(line.dropFirst("#EXT-X-VERSION:".count))
            else { return [line] }
            return ["#EXT-X-VERSION:\(max(version, 4))", "#EXT-X-I-FRAMES-ONLY"]
        }
        .joined(separator: "\n")
    }
}
