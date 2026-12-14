import Foundation

// MARK: - HLS Master Manifest Parser
//
// Parses an HLS master playlist (M3U8) and returns a map of stream height → variant URL.
// When several variants share a height, the first one listed is kept.

/// Maps stream height to the first variant URL listed for it; relative URIs resolve against `baseURL`.
public func parseHLSMasterManifest(_ manifestText: String, baseURL: URL) -> [Int: URL] {
    var variants: [Int: URL] = [:]
    let lines = manifestText.components(separatedBy: .newlines)
    var pendingHeight: Int?

    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)

        if trimmed.hasPrefix("#EXT-X-STREAM-INF") {
            pendingHeight = nil

            if let range = trimmed.range(of: #"RESOLUTION=\d+x(\d+)"#, options: .regularExpression) {
                let match = String(trimmed[range])
                if let xIdx = match.firstIndex(of: "x"),
                    let height = Int(match[match.index(after: xIdx)...])
                {
                    pendingHeight = height
                }
            }

        } else if !trimmed.hasPrefix("#"), !trimmed.isEmpty, let height = pendingHeight {
            let variantURL: URL?
            if trimmed.hasPrefix("http") {
                variantURL = URL(string: trimmed)
            } else {
                variantURL = URL(string: trimmed, relativeTo: baseURL).map { $0.absoluteURL }
            }

            if let resolvedURL = variantURL, variants[height] == nil {
                variants[height] = resolvedURL
            }
            pendingHeight = nil

        } else if trimmed.hasPrefix("#") {
            // Any tag other than #EXT-X-STREAM-INF resets pending state so
            // we don't accidentally attach a URI from a different entry.
            if pendingHeight != nil, !trimmed.hasPrefix("#EXT-X-STREAM-INF") {
                pendingHeight = nil
            }
        }
    }

    return variants
}

/// Produces an AVFoundation-safe HLS master while preserving separate audio renditions.
/// YouTube's VisionOS master mixes H.264 and VP9 variants; tvOS may select an unsupported
/// VP9 entry even when resolution hints are set. Filtering the master (rather than loading
/// a video-only variant) keeps `EXT-X-MEDIA` audio groups and removes incompatible video.
/// A variant is kept when its line contains any of `allowedVideoCodecs` (case-insensitive,
/// e.g. `"avc1"`, `"vp09.00"`) and, when `maximumHeight` is set, it is no taller. When no
/// variant is kept the input is returned unchanged. In an audio group with an original-language
/// rendition, that one becomes the only `DEFAULT=YES`.
public func filterHLSMasterManifest(
    _ manifest: String,
    maximumHeight: Int?,
    allowedVideoCodecs: [String]
) -> String {
    let lines = manifest.components(separatedBy: .newlines)
    var output: [String] = []
    var shouldDropNextURI = false
    var keptVariants = 0
    let groupsWithOriginal = audioGroupsWithOriginal(lines)

    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)

        if shouldDropNextURI {
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("#EXT-X-STREAM-INF:") {
                shouldDropNextURI = false
            } else if trimmed.hasPrefix("#") {
                output.append(line)
                continue
            } else {
                shouldDropNextURI = false
                continue
            }
        }

        if trimmed.hasPrefix("#EXT-X-STREAM-INF:") {
            let height: Int? =
                trimmed
                .range(of: #"RESOLUTION=\d+x(\d+)"#, options: .regularExpression)
                .map { String(trimmed[$0]) }
                .flatMap { $0.components(separatedBy: "x").last }
                .flatMap(Int.init)
            let codecMatches = allowedVideoCodecs.contains { trimmed.localizedCaseInsensitiveContains($0) }
            guard codecMatches, let height, height <= (maximumHeight ?? .max) else {
                shouldDropNextURI = true
                continue
            }
            keptVariants += 1
            output.append(line)
            continue
        }

        if trimmed.hasPrefix("#EXT-X-MEDIA:"),
            trimmed.localizedCaseInsensitiveContains("TYPE=AUDIO"),
            hlsMediaLineIsOriginalAudio(trimmed)
        {
            if trimmed.contains("DEFAULT=NO") {
                output.append(line.replacingOccurrences(of: "DEFAULT=NO", with: "DEFAULT=YES"))
            } else if !trimmed.contains("DEFAULT=") {
                output.append(line + ",DEFAULT=YES")
            } else {
                output.append(line)
            }
            continue
        }

        if trimmed.hasPrefix("#EXT-X-MEDIA:"), trimmed.localizedCaseInsensitiveContains("TYPE=AUDIO"),
            trimmed.contains("DEFAULT=YES"), let group = extractQuotedHLSAttribute("GROUP-ID", from: trimmed),
            groupsWithOriginal.contains(group)
        {
            output.append(line.replacingOccurrences(of: "DEFAULT=YES", with: "DEFAULT=NO"))
            continue
        }

        output.append(line)
    }

    return keptVariants > 0 ? output.joined(separator: "\n") : manifest
}

/// The `GROUP-ID`s of the audio groups that have an original-language rendition.
private func audioGroupsWithOriginal(_ lines: [String]) -> Set<String> {
    Set(
        lines.compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("#EXT-X-MEDIA:"), trimmed.localizedCaseInsensitiveContains("TYPE=AUDIO"),
                hlsMediaLineIsOriginalAudio(trimmed)
            else { return nil }
            return extractQuotedHLSAttribute("GROUP-ID", from: trimmed)
        })
}

private func hlsMediaLineIsOriginalAudio(_ line: String) -> Bool {
    if line.localizedCaseInsensitiveContains("descriptive") { return false }
    if line.localizedCaseInsensitiveContains("original")
        && !line.localizedCaseInsensitiveContains("dubbed")
    {
        return true
    }
    guard let encoded = extractQuotedHLSAttribute("YT-EXT-XTAGS", from: line) else {
        return false
    }
    let padded = encoded + String(repeating: "=", count: (4 - encoded.count % 4) % 4)
    guard let data = Data(base64Encoded: padded) else { return false }
    return data.range(of: Data("original".utf8)) != nil
        && data.range(of: Data("dubbed".utf8)) == nil
        && data.range(of: Data("descriptive".utf8)) == nil
}

// MARK: - Audio rendition (audio-only mode)

/// The audio rendition playlist to play on its own, from the audio group of the master's
/// highest-bandwidth variant: the one in `track`'s language (an audio description only for an
/// audio-description track), else the original, else the group's default.
public func hlsAudioRenditionURL(in manifest: String, for track: AudioTrack?) -> URL? {
    let lines = manifest.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
    let bandwidth = { (line: String) in hlsAttribute("BANDWIDTH", in: line).flatMap(Int.init) ?? 0 }
    let bestGroup =
        lines.filter { $0.hasPrefix("#EXT-X-STREAM-INF:") }
        .max { bandwidth($0) < bandwidth($1) }
        .flatMap { hlsAttribute("AUDIO", in: $0) }
    let renditions = lines.filter {
        $0.hasPrefix("#EXT-X-MEDIA:") && hlsAttribute("TYPE", in: $0) == "AUDIO" && hlsAttribute("URI", in: $0) != nil
            && (bestGroup == nil || hlsAttribute("GROUP-ID", in: $0) == bestGroup)
    }
    let inTrackLanguage = track.flatMap { track in
        renditions.first {
            hlsAttribute("LANGUAGE", in: $0) == track.languageCode
                && $0.localizedCaseInsensitiveContains("descriptive") == track.isAudioDescription
        }
    }
    let chosen =
        inTrackLanguage ?? renditions.first(where: hlsMediaLineIsOriginalAudio)
        ?? renditions.first { hlsAttribute("DEFAULT", in: $0) == "YES" } ?? renditions.first
    return chosen.flatMap { hlsAttribute("URI", in: $0) }.flatMap { URL(string: $0) }
}

// MARK: - Selected variant lookup (Stats for Nerds)

/// One `#EXT-X-STREAM-INF` entry, summarised for display.
public struct HLSVariantSummary: Equatable, Sendable {
    public let bandwidth: Int
    /// First (video) codec from `CODECS`, e.g. `vp09.02.51.10.01.09.16.09.00`.
    public let videoCodec: String
    /// `VIDEO-RANGE` (`SDR` when the attribute is absent).
    public let videoRange: String
    public let resolution: String

    /// e.g. `vp09.02 · PQ · 3840x2160`.
    public var displayText: String {
        let shortCodec = videoCodec.split(separator: ".").prefix(2).joined(separator: ".")
        return "\(shortCodec) · \(videoRange) · \(resolution)"
    }
}

/// Finds the variant AVPlayer is playing: `AVPlayerItemAccessLogEvent.indicatedBitrate` is
/// the selected variant's `BANDWIDTH`. Exact match first, otherwise the nearest value.
public func hlsVariant(forBandwidth bandwidth: Double, inMultivariant manifest: String) -> HLSVariantSummary? {
    guard bandwidth > 0 else { return nil }
    let variants: [HLSVariantSummary] = manifest.components(separatedBy: .newlines).compactMap { line in
        guard line.hasPrefix("#EXT-X-STREAM-INF:"),
            let bw = hlsAttribute("BANDWIDTH", in: line).flatMap(Int.init)
        else { return nil }
        let codecs = hlsAttribute("CODECS", in: line) ?? ""
        return HLSVariantSummary(
            bandwidth: bw,
            videoCodec: codecs.split(separator: ",").first.map(String.init) ?? "",
            videoRange: hlsAttribute("VIDEO-RANGE", in: line) ?? "SDR",
            resolution: hlsAttribute("RESOLUTION", in: line) ?? "?")
    }
    return variants.min { abs(Double($0.bandwidth) - bandwidth) < abs(Double($1.bandwidth) - bandwidth) }
}

/// Reads `NAME=value` or `NAME="value"` from an HLS attribute list. Matches whole attribute
/// names only, so `BANDWIDTH` does not match inside `AVERAGE-BANDWIDTH`.
private func hlsAttribute(_ name: String, in line: String) -> String? {
    guard let range = line.range(of: #"(?<=[:,])"# + name + #"=("[^"]*"|[^,]*)"#, options: .regularExpression)
    else { return nil }
    let value = line[range].dropFirst(name.count + 1)
    return String(value).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
}
