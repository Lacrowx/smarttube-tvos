import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

/// What a `/player` answer says: the video, whether it plays, its streams, captions and stats addresses.
struct PlayerAnswer {
    private let answer: JSONNode
    private let streams: JSONNode

    init(_ json: [String: Any]) {
        answer = JSONNode(json)
        streams = answer["streamingData"]
    }

    var hasStreamingData: Bool { streams.object != nil }

    // MARK: - Playability

    var playability: String { answer["playabilityStatus", "status"].string ?? "unknown" }

    var playabilityReason: String? {
        let status = answer["playabilityStatus"]
        return status["reason"].string ?? status["errorScreen", "playerErrorMessageRenderer", "subreason"].text
    }

    // MARK: - The video

    func video(id: String) -> Video {
        let details = answer["videoDetails"]
        return Video(
            id: id,
            title: details["title"].string ?? "",
            channelTitle: details["author"].string ?? "",
            channelId: details["channelId"].string,
            description: details["shortDescription"].string,
            thumbnailURL: details["thumbnail", "thumbnails"].lastImageURL,
            duration: details["lengthSeconds"].string.flatMap { Double($0) },
            viewCount: details["viewCount"].string.flatMap { Int($0) },
            isLive: details["isLiveContent"].bool ?? false
        )
    }

    var isLiveNow: Bool { answer["videoDetails", "isLive"].bool ?? false }

    // MARK: - Streams

    var hlsURL: URL? { streams["hlsManifestUrl"].url }
    var dashURL: URL? { streams["dashManifestUrl"].url }

    /// Muxed, then adaptive. A video with many audio tracks repeats an itag for each language, some
    /// entries exactly, so each counts once.
    var formats: [VideoFormat] {
        var seen = Set<String>()
        return (streams["formats"].list + streams["adaptiveFormats"].list)
            .compactMap(Self.format).filter { seen.insert($0.deduplicationKey).inserted }
    }

    /// Nil for a live stream that has ended and isn't a regular video yet: its formats still have no date. Also for one
    /// that can't be rewound: whatever time is asked for, the newest segments come.
    func sabrStream(for client: SABRClient) -> SABRStream? {
        let config = answer["playerConfig", "mediaCommonConfig", "mediaUstreamerRequestConfig"]
        guard !isLiveNow || answer["videoDetails", "isLiveDvrEnabled"].bool != false,
            let url = streams["serverAbrStreamingUrl"].url,
            let configuration = config["videoPlaybackUstreamerConfig"].string.flatMap(Data.init(base64URL:))
        else { return nil }
        let entries = streams["adaptiveFormats"].list
        let formats = entries.compactMap { Self.sabrFormat($0, isLive: isLiveNow) }
        guard !formats.isEmpty else { return nil }
        var stream = SABRStream(url: url, formats: formats, client: client, configuration: configuration)
        if isLiveNow {
            guard let seconds = entries.lazy.compactMap({ $0["targetDurationSec"].int }).first, seconds > 0 else {
                return nil
            }
            stream.liveSegmentMs = seconds * 1000
        }
        return stream
    }

    private static func sabrFormat(_ entry: JSONNode, isLive: Bool) -> SABRStream.Format? {
        let lastModified = entry["lastModified"].string.flatMap { Int($0) }
        guard let itag = entry["itag"].int, let description = format(entry), isLive || lastModified != nil
        else { return nil }
        return SABRStream.Format(
            id: SABRStream.FormatID(itag: itag, lastModified: lastModified, tags: entry["xtags"].string),
            description: description, length: entry["contentLength"].string.flatMap { Int64($0) })
    }

    private static func format(_ entry: JSONNode) -> VideoFormat? {
        guard let fields = entry.object, entry["itag"].int != nil else { return nil }
        let quality = entry["qualityLabel"].string ?? entry["quality"].string ?? "unknown"
        // Signed-in TV answers often leave out the height, though the label has it ("720p60").
        let height = entry["height"].int.flatMap { $0 == 0 ? nil : $0 } ?? Int(quality.prefix(while: \.isNumber))
        let url = entry["url"].url
        return VideoFormat(
            label: quality, width: entry["width"].int ?? 0, height: height ?? 0, fps: entry["fps"].int ?? 30,
            mimeType: entry["mimeType"].string ?? "", url: url, bitrate: entry["bitrate"].int,
            isOriginalAudio: isOriginalAudio(entry), audioLanguage: audioLanguage(entry),
            audioChannels: entry["audioChannels"].int,
            isVolumeLevelled: entry["xtags"].decodedProtobuf?.contains("drc") == true,
            signatureCipher: url == nil ? SignatureCipher(format: fields) : nil
        )
    }

    /// Original vs dubbed for one `adaptiveFormats` entry of a multi-language video, from its
    /// `audioTrack` (display name, `audioIsDefault`) and `xtags` (base64 protobuf with
    /// `acont=original` / `acont=dubbed-auto`). `nil` when the format has no `audioTrack`.
    static func isOriginalAudio(_ format: JSONNode) -> Bool? {
        let track = format["audioTrack"]
        guard track.object != nil else { return nil }
        let name = (track["displayName"].string ?? "").lowercased()
        let tags = format["xtags"].decodedProtobuf ?? ""
        if name.contains("original") || tags.contains("original") { return true }
        if name.contains("dubbed") || tags.contains("dubbed") { return false }
        return track["audioIsDefault"].bool
    }

    /// The language of the same entry: its `audioTrack` has the ID "en-US.4".
    static func audioLanguage(_ format: JSONNode) -> String? {
        let track = format["audioTrack"]
        let isAudioDescription =
            track["displayName"].string?.lowercased().contains("descriptive") == true
            || format["xtags"].decodedProtobuf?.contains("descriptive") == true
        guard !isAudioDescription, let code = track["id"].string?.prefix(while: { $0 != "." }), !code.isEmpty
        else { return nil }
        // YouTube still uses Hebrew's old code; AVFoundation names the same track "he".
        return code == "iw" ? "he" : String(code)
    }

    // MARK: - Captions

    var captionTracks: [CaptionTrack] {
        answer["captions", "playerCaptionsTracklistRenderer", "captionTracks"].list.compactMap(Self.captionTrack)
    }

    private static func captionTrack(_ track: JSONNode) -> CaptionTrack? {
        guard let address = track["baseUrl"].string, let url = webVTTURL(address) else { return nil }
        let language = track["languageCode"].string ?? ""
        let vssId = track["vssId"].string ?? ""
        let names = [track["name"].text, track["nameTranslated"].text].compactMap(\.self)
        return CaptionTrack(
            id: vssId.isEmpty ? language : vssId, baseURL: url,
            name: names.first { !$0.isEmpty } ?? language, languageCode: language,
            isAutoGenerated: vssId.hasPrefix("a.") || track["kind"].string == "asr",
            isDubTranscript: CaptionTrack.isDubTranscriptURL(address))
    }

    /// Works on the encoded items: decoded ones would turn a "%2B" in the signature into a "+",
    /// which the server reads as a space.
    private static func webVTTURL(_ address: String) -> URL? {
        guard let url = URL(string: address),
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let items = (components.percentEncodedQueryItems ?? []).filter { $0.name != "fmt" }
        components.percentEncodedQueryItems = items + [URLQueryItem(name: "fmt", value: "vtt")]
        return components.url
    }

    // MARK: - Stats

    /// The addresses to ping so the view reaches the watch history.
    var trackingURLs: PlaybackTrackingURLs? {
        let tracking = answer["playbackTracking"]
        guard let playback = tracking["videostatsPlaybackUrl", "baseUrl"].url,
            let watchtime = tracking["videostatsWatchtimeUrl", "baseUrl"].url
        else { return nil }
        return PlaybackTrackingURLs(playbackURL: playback, watchtimeURL: watchtime)
    }

    // MARK: - For the log

    /// The muxed formats, to see why only 360p plays.
    var muxedSummary: String {
        let entries = streams["formats"].list.compactMap { entry -> String? in
            guard let itag = entry["itag"].int else { return nil }
            let quality = entry["qualityLabel"].string ?? entry["quality"].string ?? "?"
            let bitrate = entry["bitrate"].int.map { "\($0 / 1000)kbps" } ?? "?"
            return "itag=\(itag) \(quality) \(bitrate) url=\(entry["url"].string == nil ? "no" : "yes")"
        }
        return entries.isEmpty ? "none" : entries.joined(separator: "; ")
    }

    var adaptiveSummary: String {
        let entries = streams["adaptiveFormats"].list
        let client = entries.lazy.filter { $0["mimeType"].string?.hasPrefix("video/") == true }
            .compactMap { $0["url"].string }.first?
            .components(separatedBy: "&").first { $0.hasPrefix("c=") }
        let keys = streams.object?.keys.sorted().prefix(12) ?? []
        return
            "adaptiveHeights=\(entries.compactMap { $0["height"].int }.prefix(8)) firstAdaptiveC=\(client ?? "none") streamingKeys=\(keys)"
    }
}

extension InnerTubeAPI {

    /// Classifies a `/player` response that has no streams.
    /// - "Sign in to confirm you're not a bot" is YouTube's bot check on the network, sent as
    ///   `LOGIN_REQUIRED`. It must become `ipBlocked`, checked before the sign-in rules: as
    ///   `signInRequired` it skipped the blocked-network short-circuit, and opening one video
    ///   sent ~40 `/player` requests from the blocked IP.
    /// - Sign-in / age-gate next, so the caller shows "Sign In" not "Try Again".
    /// - Other IP-block wording (VPN, proxy, …), then generic unavailable.
    static func unplayableError(status: String, reason: String) -> APIError {
        let lower = reason.lowercased()
        if lower.contains("not a bot") {
            return .ipBlocked(reason)
        }
        let signInStatuses: Set<String> = ["LOGIN_REQUIRED", "AGE_VERIFICATION_REQUIRED", "AGE_CHECK_REQUIRED"]
        if signInStatuses.contains(status) {
            return .signInRequired
        }
        let signInKeywords = ["sign in", "age-restricted", "age restricted", "18+", "age verification"]
        if signInKeywords.contains(where: { lower.contains($0) }) {
            return .signInRequired
        }
        let ipBlockKeywords = ["your ip", "ip address", "vpn", "proxy", "sign in to confirm"]
        if ipBlockKeywords.contains(where: { lower.contains($0) }) || YouTubeText.mentionsBot(lower) {
            return .ipBlocked(reason)
        }
        return .unavailable(reason)
    }

    nonisolated func parsePlayerInfo(
        from json: [String: Any], videoId: String, acceptsSignatureCipher: Bool = false, sabrClient: SABRClient? = nil
    ) throws -> PlayerInfo {
        let answer = PlayerAnswer(json)
        let (playability, reason) = (answer.playability, answer.playabilityReason)
        tubeLog.notice(
            "parsePlayerInfo id=\(videoId, privacy: .public) playability=\(playability, privacy: .public) reason=\(reason ?? "nil", privacy: .public) hasStreamingData=\(answer.hasStreamingData, privacy: .public)"
        )
        // Before anything else, so callers don't fetch related videos or segments for nothing.
        guard answer.hasStreamingData || playability == "OK" else {
            let reason = reason ?? String(localized: "This video is unavailable (\(playability))")
            tubeLog.error("❌ parsePlayerInfo: unplayable — \(reason, privacy: .public)")
            throw Self.unplayableError(status: playability, reason: reason)
        }
        if let stream = sabrClient.flatMap(answer.sabrStream) {
            return PlayerInfo(
                video: answer.video(id: videoId), sabr: stream, hlsURL: answer.hlsURL,
                captionTracks: answer.captionTracks, trackingURLs: answer.trackingURLs,
                endCards: parseEndCards(from: json))
        }
        let info = PlayerInfo(
            video: answer.video(id: videoId), formats: answer.formats, hlsURL: answer.hlsURL,
            dashURL: answer.dashURL, captionTracks: answer.captionTracks, trackingURLs: answer.trackingURLs,
            endCards: parseEndCards(from: json), isLiveNow: answer.isLiveNow)
        tubeLog.notice(
            "parsePlayerInfo id=\(videoId, privacy: .public) hls=\(info.hlsURL != nil, privacy: .public) dash=\(info.dashURL != nil, privacy: .public) formats=\(info.formats.count, privacy: .public) captions=\(info.captionTracks.count, privacy: .public) endCards=\(info.endCards.count, privacy: .public) tracking=\(info.trackingURLs != nil, privacy: .public) muxed=[\(answer.muxedSummary, privacy: .public)] \(answer.adaptiveSummary, privacy: .public)"
        )
        guard info.hlsURL != nil || !info.formats.isEmpty else {
            throw APIError.unavailable(String(localized: "This video is unavailable"))
        }
        // Formats without addresses (SABR only), or with a cipher this caller doesn't solve: an error,
        // so that the caller tries its next source.
        let hasStream = info.formats.contains { $0.url != nil || acceptsSignatureCipher && $0.signatureCipher != nil }
        guard info.hlsURL != nil || hasStream else {
            tubeLog.error("❌ parsePlayerInfo: streamingData present but all format URLs are nil (SABR only or cipher)")
            throw APIError.missingStreamURLs
        }
        return info
    }
}
