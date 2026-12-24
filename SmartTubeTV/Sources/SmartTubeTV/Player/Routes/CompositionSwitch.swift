import Foundation
import SmartTubeCore

/// What a quality picked for a video of separate files plays.
@MainActor
enum CompositionSwitch {
    case files(CompositionFiles)
    /// The CDN would leave the request for these files open for good.
    case stalls
    /// The answer has nothing to play in that quality.
    case missing(String)

    /// - Parameter format: the pick; nil for Auto, the best there is up to `height`.
    /// - Parameter height: `PlaybackEnvironment.maximumHeight(for:)` of the picked quality.
    /// - Parameter codecs: `PlaybackEnvironment.codecs`.
    /// - Parameter audioChannels: the most audio channels the output plays.
    /// - Parameter audioLanguage: the language picked in Settings; nil for the original.
    /// - Parameter server: serves the files that play now.
    init(
        to format: VideoFormat?, upTo height: Int?, in info: PlayerInfo, codecs: [VideoCodec], audioChannels: Int,
        audioLanguage: String?, server: IPv4StreamServer?
    ) {
        guard let video = Self.videoURL(for: format, upTo: height, in: info, codecs: codecs) else {
            self = .missing("No adaptive video URL")
            return
        }
        guard
            let audio = info.bestAdaptiveAudioFormat(
                upToChannels: audioChannels, preferredLanguage: audioLanguage)?.url
        else {
            self = .missing("No adaptive audio URL")
            return
        }
        if PlaybackQualityManager.urlHasRqhEnforcement(video) || PlaybackQualityManager.urlHasRqhEnforcement(audio) {
            self = .stalls
            return
        }
        self = .files(CompositionFiles(playingAnswersVideo: video, audio: audio, through: server))
    }

    /// The menu may hold another client's files (SABR, -11828), so one from the answer that plays comes
    /// first, unless it has none at or below the picked height.
    private static func videoURL(
        for format: VideoFormat?, upTo height: Int?, in info: PlayerInfo, codecs: [VideoCodec]
    ) -> URL? {
        let best = PlaybackQualityManager.selectBestVideoFormat(
            from: info.formats.filter { $0.isDecodable(with: codecs) }, preferredMaxHeight: format?.height ?? height,
            preferH264: false)
        guard let format else { return best?.url }
        if let best, best.height <= format.height { return best.url }
        return format.mimeType.hasPrefix("video/mp4") && format.isDecodable(with: codecs) ? format.url : nil
    }
}
