import Foundation

// MARK: - The audio files of a player answer

extension PlayerInfo {
    /// Best stereo audio-only MP4 URL: the original-language track first (multi-language
    /// videos list dubs too), then the highest bitrate.
    /// Used together with bestAdaptiveVideoURL for the merge fallback.
    public var bestAdaptiveAudioURL: URL? {
        bestAdaptiveAudioFormat?.url
    }

    /// The stereo audio-only MP4 format `bestAdaptiveAudioURL` plays.
    public var bestAdaptiveAudioFormat: VideoFormat? { bestAdaptiveAudioFormat(upToChannels: 2) }

    /// The audio-only MP4 format to play on an output of `maximumChannels` channels: a track in
    /// `preferredLanguage` first, then the original-language one, then the most channels up to that, then one
    /// whose volume isn't levelled, then the highest bitrate. A video with only more channels gets those, which
    /// the player mixes down.
    public func bestAdaptiveAudioFormat(
        upToChannels maximumChannels: Int, preferredLanguage: String? = nil
    ) -> VideoFormat? {
        let playable = formats.filter { $0.isPlayableAudio && canLoad($0) }
        let fitting = playable.filter { ($0.audioChannels ?? 2) <= maximumChannels }
        return (fitting.isEmpty ? playable : fitting).max {
            Self.audioRank($0, preferredLanguage).lexicographicallyPrecedes(Self.audioRank($1, preferredLanguage))
        }
    }

    /// The audio file `bestAdaptiveAudioFormat(upToChannels:)` picks, when it has more channels than stereo.
    public func surroundSoundFormat(upToChannels maximumChannels: Int) -> VideoFormat? {
        bestAdaptiveAudioFormat(upToChannels: maximumChannels).flatMap { ($0.audioChannels ?? 2) > 2 ? $0 : nil }
    }

    /// The best stereo file of each language of a video with several, the original's first; else none.
    public var audioFormatsByLanguage: [VideoFormat] {
        let named = formats.filter {
            $0.isPlayableAudio && canLoad($0) && $0.audioLanguage != nil && ($0.audioChannels ?? 2) <= 2
        }
        let best = Dictionary(grouping: named, by: \.audioLanguage).values.compactMap { files in
            files.max { Self.audioRank($0, nil).lexicographicallyPrecedes(Self.audioRank($1, nil)) }
        }
        guard best.count > 1 else { return [] }
        return best.sorted {
            ($0.isOriginalAudio == true ? 0 : 1, $0.audioLanguage ?? "")
                < ($1.isOriginalAudio == true ? 0 : 1, $1.audioLanguage ?? "")
        }
    }

    /// Whether there are audio tracks in other languages than the original.
    public var isDubbed: Bool { formats.contains { $0.isPlayableAudio && $0.isOriginalAudio == false } }

    /// Whether the video has audio tracks this answer leaves out: some clients are told of the original only.
    /// YouTube names the language only for a video with several.
    public var hidesDubs: Bool { !isDubbed && formats.contains { $0.isPlayableAudio && $0.isOriginalAudio != nil } }

    /// Whether the video has audio in several languages, but this answer none in `language`.
    public func lacksAudio(in language: String?) -> Bool {
        guard let language else { return false }
        let tracks = formats.filter { $0.isPlayableAudio && $0.isOriginalAudio != nil }
        return !tracks.isEmpty
            && tracks.allSatisfy {
                $0.audioLanguage?.audioFit(for: language, isOriginal: $0.isOriginalAudio == true) ?? 0 == 0
            }
    }

    /// A copy with the video files of `other`, another answer for the same video, beside its own audio.
    public func takingVideoFiles(of other: PlayerInfo) -> PlayerInfo {
        var paired = self
        paired.formats =
            other.formats.filter { $0.mimeType.hasPrefix("video/") }
            + formats.filter { $0.mimeType.hasPrefix("audio/") }
        return paired
    }

    /// Preferred language, original language, channels, volume, bitrate and codec, compared in that order;
    /// higher is better.
    /// At the same bitrate Dolby Digital Plus comes before Dolby Digital, as the newer codec:
    /// YouTube serves both as 5.1 at 384 kbit/s.
    private static func audioRank(_ format: VideoFormat, _ preferredLanguage: String?) -> [Int] {
        let preferred = preferredLanguage.flatMap { wanted in
            format.audioLanguage?.audioFit(for: wanted, isOriginal: format.isOriginalAudio == true)
        }
        let language =
            switch format.isOriginalAudio {
            case true: 2
            case nil: 1
            case false: 0
            }
        let isEAC3 = DASHToHLS.codecs(fromMimeType: format.mimeType) == "ec-3" ? 1 : 0
        let volume = format.isVolumeLevelled ? 0 : 1
        return [preferred ?? 0, language, format.audioChannels ?? 2, volume, format.bitrate ?? 0, isEAC3]
    }
}
