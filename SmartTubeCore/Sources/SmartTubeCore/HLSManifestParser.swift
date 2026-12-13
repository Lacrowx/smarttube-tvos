import Foundation

// MARK: - HLS Master Manifest Parser
//
// Parses an HLS master playlist (M3U8) and returns a map of stream height → variant URL.
// Extracted from PlaybackQualityManager.fetchHLSVariantURLs (task #133, SRP-1).
//
// On iOS/macOS the parser prefers the H.264 (avc1) variant when both HEVC and H.264
// are present at the same resolution. On tvOS the first-seen variant is kept as-is
// (tvOS hardware decoders handle HEVC efficiently with lower power consumption).

/// Parses `manifestText` as an HLS master playlist and returns a map of
/// stream height (e.g. 1080) → absolute variant playlist URL.
///
/// - Parameters:
///   - manifestText: The raw text content of the `.m3u8` master playlist.
///   - baseURL: Base URL used to resolve relative URIs in the manifest.
/// - Returns: Dictionary mapping height in pixels to the best variant URL for that height.
public func parseHLSMasterManifest(_ manifestText: String, baseURL: URL) -> [Int: URL] {
    var variants: [Int: URL] = [:]
    var variantIsH264: [Int: Bool] = [:]
    let lines = manifestText.components(separatedBy: .newlines)
    var pendingHeight: Int? = nil
    var pendingIsH264: Bool = false

    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)

        if trimmed.hasPrefix("#EXT-X-STREAM-INF") {
            pendingHeight = nil
            pendingIsH264 = false

            if let range = trimmed.range(of: #"RESOLUTION=\d+x(\d+)"#, options: .regularExpression) {
                let match = String(trimmed[range])
                if let xIdx = match.firstIndex(of: "x"),
                    let height = Int(match[match.index(after: xIdx)...])
                {
                    pendingHeight = height
                }
            }
            if let codecsRange = trimmed.range(of: #"CODECS="[^"]*""#, options: .regularExpression) {
                pendingIsH264 = trimmed[codecsRange].contains("avc1")
            }

        } else if !trimmed.hasPrefix("#"), !trimmed.isEmpty, let height = pendingHeight {
            let variantURL: URL?
            if trimmed.hasPrefix("http") {
                variantURL = URL(string: trimmed)
            } else {
                variantURL = URL(string: trimmed, relativeTo: baseURL).map { $0.absoluteURL }
            }

            if let resolvedURL = variantURL {
                if variants[height] == nil {
                    variants[height] = resolvedURL
                    variantIsH264[height] = pendingIsH264
                } else {
                }
            }
            pendingHeight = nil
            pendingIsH264 = false

        } else if trimmed.hasPrefix("#") {
            // Any tag other than #EXT-X-STREAM-INF resets pending state so
            // we don't accidentally attach a URI from a different entry.
            if pendingHeight != nil, !trimmed.hasPrefix("#EXT-X-STREAM-INF") {
                pendingHeight = nil
                pendingIsH264 = false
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
