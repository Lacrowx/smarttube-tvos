import Foundation

/// Settings → Playback Check: what this Apple TV can play, and whether YouTube gives this
/// network streams. Each line is a `PlaybackCheck.Finding`.
public enum PlaybackCheck {

    public enum Status: Sendable, Equatable {
        /// A fact, neither good nor bad.
        case info
        case ok
        /// Plays, with a limit or a step the user can take.
        case notice
        case problem
        case notChecked
    }

    public struct Finding: Sendable, Equatable, Identifiable {
        /// English, also the finding's identifier; views look it up in the string catalog.
        public let title: String
        public let value: String
        public let status: Status
        /// What it means or what to do; nil when the value says it all.
        public let detail: String?
        public var id: String { title }

        public init(_ title: String, _ value: String, _ status: Status, detail: String? = nil) {
            self.title = title
            self.value = value
            self.status = status
            self.detail = detail
        }
    }
}

// MARK: - This Apple TV

extension PlaybackCheck {

    /// What the device and its current display mode allow.
    public struct Device: Sendable, Equatable {
        /// `hw.machine`, e.g. "AppleTV11,1".
        public let modelIdentifier: String
        /// The display mode's height: 2160 for a 4K mode.
        public let displayHeight: Int
        /// The display mode and the TV allow HDR.
        public let hdrDisplay: Bool
        /// Match Content is on in the Apple TV's settings, for the frame rate, the dynamic range or both.
        public let matchesContent: Bool
        public let vp9Decoder: Bool
        public let av1Decoder: Bool
        public let codecSetting: AppSettings.TVVideoCodec

        public init(
            modelIdentifier: String, displayHeight: Int, hdrDisplay: Bool, matchesContent: Bool, vp9Decoder: Bool,
            av1Decoder: Bool, codecSetting: AppSettings.TVVideoCodec
        ) {
            self.modelIdentifier = modelIdentifier
            self.displayHeight = displayHeight
            self.hdrDisplay = hdrDisplay
            self.matchesContent = matchesContent
            self.vp9Decoder = vp9Decoder
            self.av1Decoder = av1Decoder
            self.codecSetting = codecSetting
        }

        public var modelName: String {
            switch modelIdentifier {
            case "AppleTV5,3": "Apple TV HD"
            case "AppleTV6,2": "Apple TV 4K (1st generation)"
            case "AppleTV11,1": "Apple TV 4K (2nd generation)"
            case "AppleTV14,1": "Apple TV 4K (3rd generation)"
            case "AppleTV18,1": "Apple TV 4K (4th generation)"
            default: modelIdentifier
            }
        }

        /// What plays with the current Video Codec setting, best first; empty for H.264.
        private var playableCodecs: [AppSettings.TVVideoCodec] {
            codecSetting.playbackOrder(vp9Supported: vp9Decoder, av1Supported: av1Decoder)
        }

        public var findings: [Finding] {
            [
                Finding("Model", modelName, .info),
                Finding("Display", displayValue, displayHeight >= 2160 ? .ok : .notice, detail: displayDetail),
                contentMatching,
                Finding("Video Decoding", decodingValue, vp9Decoder ? .ok : .notice, detail: decodingDetail),
                bestQuality,
            ]
        }

        private var displayValue: String {
            let resolution = displayHeight >= 2160 ? "4K" : "\(displayHeight)p"
            return "\(resolution) \(hdrDisplay ? "HDR" : "SDR")"
        }

        private var displayDetail: String? {
            displayHeight >= 2160
                ? nil
                : String(
                    localized:
                        "Videos play up to \(String(displayHeight))p. For a 4K TV, set the Apple TV's Settings → Video and Audio → Format to 4K."
                )
        }

        private var contentMatching: Finding {
            guard !matchesContent else { return Finding("Match Content", String(localized: "On"), .ok) }
            return Finding(
                "Match Content", String(localized: "Off"), .notice,
                detail: String(
                    localized:
                        "Display Mode has no effect. For the TV to follow each video's frame rate and HDR, turn on both options in the Apple TV's Settings → Video and Audio → Match Content."
                ))
        }

        private var decodingValue: String {
            switch (av1Decoder, vp9Decoder) {
            case (true, true): String(localized: "AV1, VP9 and H.264")
            case (true, false): String(localized: "AV1 and H.264")
            case (false, true): String(localized: "VP9 and H.264")
            case (false, false): "H.264"
            }
        }

        private var decodingDetail: String? {
            vp9Decoder
                ? nil
                : String(localized: "YouTube streams above 1080p need VP9 or AV1, so this Apple TV plays up to 1080p.")
        }

        private var bestQuality: Finding {
            guard let codec = playableCodecs.first else {
                let limit = min(displayHeight, 1080)
                guard vp9Decoder else { return Finding("Best Quality Here", "\(limit)p SDR", .notice) }
                return Finding(
                    "Best Quality Here", "\(limit)p SDR", .notice,
                    detail: String(
                        localized: "Video Codec is set to H.264. Choose VP9 in Settings → Player for 4K and HDR."))
            }
            let height = min(displayHeight, 2160)
            let value = "\(height)p \(hdrDisplay ? "HDR" : "SDR") (\(codec == .av1 ? "AV1" : "VP9"))"
            let detail =
                av1Decoder && codecSetting == .vp9
                ? String(
                    localized:
                        "This Apple TV also decodes AV1, which you can choose in Settings → Player → Video Codec.")
                : nil
            return Finding("Best Quality Here", value, .ok, detail: detail)
        }
    }
}
