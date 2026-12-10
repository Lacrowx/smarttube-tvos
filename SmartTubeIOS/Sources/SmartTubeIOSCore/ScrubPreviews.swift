import Foundation

/// Preview pictures while scrubbing. AVPlayer takes them from an HLS keyframe playlist, which
/// YouTube's manifests don't have. Each of its segments starts with a keyframe, so the playlist
/// of a small variant, marked as keyframes only, does the job.
public enum ScrubPreviews {
    /// The tallest variant used: larger ones load too slowly to keep up with scrubbing.
    static let maximumHeight = 240
    /// Query that marks a variant's playlist URL as the one for previews.
    private static let marker = "scrub-previews"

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

    /// The variant playlist behind the keyframe track `added(toMultivariant:scheme:)` made.
    public static func variant(inMultivariant multivariant: String) -> URL? {
        multivariant.firstMatch(of: /#EXT-X-I-FRAME-STREAM-INF:.*URI="([^"]*)"/)
            .flatMap { URL(string: String($0.1)) }.flatMap(variant(of:))
    }

    /// A variant's playlist marked as keyframes only, which takes at least HLS version 4.
    public static func keyframePlaylist(fromMedia playlist: String) -> String {
        playlist.components(separatedBy: "\n").flatMap { line -> [String] in
            guard line.hasPrefix("#EXT-X-VERSION:"), let version = Int(line.dropFirst("#EXT-X-VERSION:".count))
            else { return [line] }
            return ["#EXT-X-VERSION:\(max(version, 4))", "#EXT-X-I-FRAMES-ONLY"]
        }
        .joined(separator: "\n")
    }
}
