import Foundation

// MARK: - AudioTrack

/// A single audio rendition from an HLS manifest, exposed via AVMediaSelectionGroup.
/// AVMediaSelectionOption itself is not Sendable, so we snapshot the data we need
/// into this struct at load time; the actual option is kept in PlaybackViewModel.
public struct AudioTrack: Identifiable, Hashable, Sendable {
    /// BCP 47 language tag from the HLS rendition (e.g. "en", "es-419", "fr").
    public let id: String
    public let name: String
    /// ISO 639-1 / BCP 47 language code — same value as `id` for #EXT-X-MEDIA tracks.
    public let languageCode: String
    /// `true` when this is the HLS `DEFAULT=YES` rendition (the original audio).
    public let isOriginal: Bool
    /// The `YT-EXT-AUDIO-CONTENT-ID` value used to filter HLS variants via the proxy.
    /// `nil` for tracks sourced from `#EXT-X-MEDIA` groups (AVMediaSelectionGroup path)
    /// and for the synthetic "Original" entry added when the original-audio variant
    /// lacks a `YT-EXT-AUDIO-CONTENT-ID` attribute. When `nil`, the proxy keeps
    /// variants that have *no* `YT-EXT-AUDIO-CONTENT-ID` (i.e. the original stream).
    public let contentID: String?
    /// `true` for an audio description track (a narrated version for blind and low-vision
    /// viewers). YouTube gives these the content ID suffix `.2` (`en.2`), the original `.4`.
    /// They are never auto-selected and never treated as the original.
    public let isAudioDescription: Bool

    public init(
        id: String, name: String, languageCode: String, isOriginal: Bool,
        contentID: String? = nil, isAudioDescription: Bool = false
    ) {
        self.id = id
        self.name = name
        self.languageCode = languageCode
        self.isOriginal = isOriginal && !isAudioDescription
        self.contentID = contentID
        self.isAudioDescription = isAudioDescription
    }

    public func withOriginal(_ isOriginal: Bool) -> AudioTrack {
        AudioTrack(
            id: id, name: name, languageCode: languageCode, isOriginal: isOriginal,
            contentID: contentID, isAudioDescription: isAudioDescription)
    }

    /// Display name for an audio description track, e.g. "English (audio description)".
    public static func audioDescriptionName(for languageName: String) -> String {
        "\(languageName) (audio description)"
    }
}

// MARK: - Picker order

public extension Array where Element == AudioTrack {
    /// Audio picker order: the original track, then English, then German, then the rest by name.
    func sortedForPicker() -> [AudioTrack] {
        func rank(_ track: AudioTrack) -> Int {
            if track.isOriginal { return 0 }
            if track.isAudioDescription { return 4 }
            let base = track.languageCode.components(separatedBy: "-").first?.lowercased() ?? ""
            switch base {
            case "en": return 1
            case "de": return 2
            default: return 3
            }
        }
        return sorted {
            (rank($0), $0.name.localizedLowercase) < (rank($1), $1.name.localizedLowercase)
        }
    }
}

// MARK: - Auto-selection

extension String {
    /// Whether this language code is `base` in any region: "en-US" is "en", "fil" isn't "fi".
    func isLanguage(_ base: String) -> Bool { self == base || hasPrefix(base + "-") }

    /// How well a track in this language suits the one wanted: 0 for another language, more for a
    /// closer match. The original comes before a dub into another region's variant of its language.
    func audioFit(for wanted: String, isOriginal: Bool) -> Int {
        guard isLanguage(wanted.components(separatedBy: "-").first ?? wanted) else { return 0 }
        if isOriginal { return 3 }
        return self == wanted ? 2 : 1
    }
}

public extension AudioTrack {
    /// The track a video starts with: in the language picked in Settings (`preferredLanguage`), else
    /// the original, then English, then the first track. The device language is deliberately not
    /// used: on a German Apple TV it picked German AI dubs. Audio description tracks are never
    /// picked automatically unless they are the only tracks.
    static func autoSelect(from allTracks: [AudioTrack], preferredLanguage: String?) -> AudioTrack? {
        let regular = allTracks.filter { !$0.isAudioDescription }
        let tracks = regular.isEmpty ? allTracks : regular
        if let preferredLanguage {
            let fits = tracks.map { $0.languageCode.audioFit(for: preferredLanguage, isOriginal: $0.isOriginal) }
            if let best = fits.max(), best > 0, let index = fits.firstIndex(of: best) { return tracks[index] }
        }
        return tracks.first(where: \.isOriginal)
            ?? tracks.first(where: { $0.languageCode.isLanguage("en") })
            ?? tracks.first
    }
}
