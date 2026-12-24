import Foundation
import os.log

private let proxyLog = Logger(subsystem: appSubsystem, category: "HLSProxy")

/// What `YTHLSProxyLoader` changes in YouTube's HLS playlists.
enum HLSPlaylistRewriting {
    /// Per-quality playlists sometimes lack #EXTINF (AVPlayer: -12881): rebuilds the durations from
    /// `/len/{ms}/` in the segment URLs.
    static func withSegmentDurations(_ playlist: String) -> String {
        let rawLines = playlist.components(separatedBy: "\n")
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
        proxyLog.notice(
            "[HLSProxy] synthesized #EXTINF for \(segmentCount) segments; targetDuration=\(Int(ceil(maxDurationSecs)))s"
        )
        return result
    }

    /// Declares `exact` where YouTube rounded it to a whole number (`DASHToHLS.frameRate`).
    static func withFrameRate(_ exact: Double, multivariant playlist: String) -> String {
        playlist.replacing(/FRAME-RATE=(\d+)(?![\d.])/) { match in
            guard let declared = Int(match.1) else { return String(match.0) }
            let frameRate = DASHToHLS.frameRate(declared: declared, exact: exact)
            return "FRAME-RATE=\(DASHToHLS.frameRateText(frameRate))"
        }
    }

    /// Audio rendition and variant playlists must go through the proxy (`scheme`), which sends the
    /// desktop-Safari User-Agent. AVFoundation's own User-Agent is rejected by manifest.googlevideo.com,
    /// which leaves loadMediaSelectionGroup empty and the audio language selector missing.
    /// Segment URLs inside rendition playlists stay https:// and are served natively by AVPlayer
    /// (binary media data can't be routed through AVAssetResourceLoaderDelegate without -12881).
    static func proxied(multivariant playlist: String, scheme proxyScheme: String) -> String {
        let lines = playlist.components(separatedBy: "\n")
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
        guard audioGroupCount > 0 || variantCount > 0 else {
            let extMediaCount = lines.filter { $0.hasPrefix("#EXT-X-MEDIA:") }.count
            proxyLog.notice(
                "[HLSProxy] 0 #EXT-X-MEDIA URIs rewritten; total EXT-X-MEDIA lines=\(extMediaCount); checking YT-EXT-AUDIO-CONTENT-ID variants"
            )
            return playlist
        }
        proxyLog.notice(
            "[HLSProxy] rewrote \(audioGroupCount) #EXT-X-MEDIA + \(variantCount) variant URIs to \(proxyScheme)://"
        )
        return rewrittenLines.joined(separator: "\n")
    }

    /// Keeps only the original-audio #EXT-X-STREAM-INF variants (those without
    /// YT-EXT-AUDIO-CONTENT-ID); dubbed variants are dropped.
    static func withOriginalAudioOnly(multivariant playlist: String) -> String {
        let lines = playlist.components(separatedBy: "\n")
        let hasVariants = lines.contains {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("#EXT-X-STREAM-INF:")
        }
        guard hasVariants else { return playlist }
        var filteredLines: [String] = []
        var pendingKeep: Bool?
        var keptVariantCount = 0

        for line in lines {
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

        guard keptVariantCount > 0 else {
            // No variants matched — serve unfiltered manifest so AVPlayer can always load.
            proxyLog.notice(
                "[HLSProxy] language filter: lang=original matched 0 variants — serving unfiltered manifest"
            )
            return playlist
        }
        proxyLog.notice("[HLSProxy] language filter: lang=original kept \(keptVariantCount) variant(s)")
        return filteredLines.joined(separator: "\n")
    }
}
