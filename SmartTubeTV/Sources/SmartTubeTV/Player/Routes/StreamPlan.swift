import SmartTubeCore

/// Which streams of an answer are tried, best first, and why others are left out. Depends on nothing
/// but what it is given, so the choice for an answer can be tested as a table. The clients that are
/// asked for an answer, and their order, are in `FallbackCascade`.
@MainActor
struct StreamPlan {
    private(set) var routes: [any StreamRoute] = []
    private(set) var leftOut: [String] = []

    /// What the choice depends on besides the answer.
    struct Conditions {
        /// `PlaybackEnvironment.maximumHeight(for:)` of the quality picked for the video, else of the default.
        var maximumHeight: Int?
        /// The same for a composition, which has one quality: for Auto the display's height.
        var compositionHeight: Int
        /// Whether the display can show HDR.
        var allowsHDR: Bool
        /// Whether the device decodes AV1.
        var decodesAV1: Bool
        /// What AV1 and WebM files must reach to be worth it: more than the 1080p of the regular
        /// stream, or anything when there is no regular stream.
        var minimumUHDHeight: Int
        /// The most audio channels the output plays (2 for stereo).
        var audioChannels = 2
        /// The language picked in Settings; nil for the original.
        var audioLanguage: String?

        /// The audio file for a stream of separate files.
        func audio(of info: PlayerInfo) -> VideoFormat? {
            info.bestAdaptiveAudioFormat(upToChannels: audioChannels, preferredLanguage: audioLanguage)
        }
    }

    /// The streams any client's answer can have.
    /// - Parameter progressive: also the 360p file, the last resort.
    init(_ info: PlayerInfo, _ attempt: StreamAttempt, progressive: Bool, conditions: Conditions) {
        if let playlist = info.hlsURL {
            routes.append(HLSRoute(attempt: attempt.using(.hls), info: info, playlist: playlist))
        }
        addComposition(of: info, attempt, conditions: conditions)
        if progressive, let file = info.bestMuxedDownloadURL {
            // They serve binary data, which AVPlayer can't open (-11828).
            if file.absoluteString.contains("c=TVHTML5") {
                leftOut.append("progressive file: SABR")
            } else {
                routes.append(ProgressiveRoute(attempt: attempt.using(.muxed), info: info, file: file))
            }
        }
    }

    private mutating func addComposition(of info: PlayerInfo, _ attempt: StreamAttempt, conditions: Conditions) {
        // H.264 is preferred because Android-client AV1 needs a proof-of-origin token (HTTP 403).
        let best = PlaybackQualityManager.selectBestVideoFormat(
            from: info.formats, preferredMaxHeight: conditions.compositionHeight, preferH264: true)
        guard let video = best?.url, let audio = conditions.audio(of: info)?.url else { return }
        let composition = CompositionRoute(
            attempt: attempt.using(.composition), info: info, video: video, audio: audio)
        if info.hasOnlyTVClientFiles {
            // Loading their tracks stalls for 60 s and then fails (-11828).
            leftOut.append("composition: SABR")
        } else if !info.containsRqhAdaptiveFormats {
            routes += [composition, LateHLSRoute(attempt: attempt, info: info)]
        } else if attempt.profile.exemptFromRqh {
            routes.append(composition)
        } else {
            // Loading their tracks stalls for 8 s.
            leftOut.append("composition: rqh=1")
        }
    }

    /// The streams of the VisionOS answer for the chosen `codecs`, best first.
    init(visionOS info: PlayerInfo, codecs: [AppSettings.TVVideoCodec], conditions: Conditions) {
        for codec in codecs {
            switch codec {
            case .av1: add(AV1Route(info, tvSignIn: nil, conditions: conditions), else: "no AV1 above 1080p")
            case .vp9:
                let vp9 = StreamPlan(
                    info, StreamAttempt(.visionOS, .firstChoice), progressive: false, conditions: conditions)
                routes += vp9.routes
                leftOut += vp9.leftOut
            case .h264, .auto: break
            }
        }
    }

    /// The streams of the TV sign-in's answer after a network block: AV1 whenever the device decodes
    /// it, also for the VP9 setting.
    init(signedIn info: PlayerInfo, codecs: [AppSettings.TVVideoCodec], conditions: Conditions) {
        if conditions.decodesAV1 {
            add(AV1Route(info, tvSignIn: .networkBlock, conditions: conditions), else: "no AV1")
        }
        guard codecs.contains(.vp9) else { return }
        if conditions.allowsHDR {
            add(WebMRoute(info, hdr: true, tvSignIn: .networkBlock, conditions: conditions), else: "no HDR VP9")
        }
        add(
            WebMRoute(info, hdr: false, tvSignIn: .networkBlock, conditions: conditions), else: "no VP9 or no MP4 audio"
        )
    }

    /// The streams of the TV sign-in's answer for its surround sound, in the order of `codecs`, at
    /// any height; none when the answer has no more channels than stereo for the output, or has
    /// dubs: these streams have one language.
    /// - Parameter regular: the answer whose stereo streams play otherwise. Its picture goes with the
    ///   surround sound where it is taller: the CDN refuses some videos' top file from the TV sign-in.
    init(
        surroundSound info: PlayerInfo, beside regular: PlayerInfo? = nil, codecs: [AppSettings.TVVideoCodec],
        conditions: Conditions
    ) {
        guard info.surroundSoundFormat(upToChannels: conditions.audioChannels) != nil else {
            leftOut.append("no surround sound for \(conditions.audioChannels) channels")
            return
        }
        guard !info.isDubbed else {
            leftOut.append("dubbed: the stereo streams have the language menu")
            return
        }
        var conditions = conditions
        conditions.minimumUHDHeight = 0
        for codec in codecs {
            switch codec {
            case .av1:
                let info = Self.withTallerPicture(info, of: regular) {
                    $0.av1VideoLadder(maximumHeight: conditions.maximumHeight, allowsHDR: conditions.allowsHDR)
                }
                add(AV1Route(info, tvSignIn: .surroundSound, conditions: conditions), else: "no AV1")
            case .vp9:
                for hdr in conditions.allowsHDR ? [true, false] : [false] {
                    let info = Self.withTallerPicture(info, of: regular) {
                        $0.vp9VideoLadder(hdr: hdr, maximumHeight: conditions.maximumHeight)
                    }
                    add(
                        WebMRoute(info, hdr: hdr, tvSignIn: .surroundSound, conditions: conditions),
                        else: hdr ? "no HDR VP9" : "no VP9")
                }
            case .h264, .auto: break
            }
        }
    }

    /// The stream of `source`'s answer whose files have no addresses.
    /// - Parameter surroundSound: plays instead of its own sound, if it is found.
    init(
        sabr info: PlayerInfo, _ source: SABRSource, codecs: [AppSettings.TVVideoCodec], conditions: Conditions,
        surroundSound: SABRSurroundSound? = nil
    ) {
        let route = SABRRoute(info, from: source, codecs: codecs, conditions: conditions, surroundSound: surroundSound)
        add(route, else: "no SABR files")
    }

    /// `info`, with `other`'s video files when its `ladder` reaches higher.
    private static func withTallerPicture(
        _ info: PlayerInfo, of other: PlayerInfo?, ladder: (PlayerInfo) -> [VideoFormat]
    ) -> PlayerInfo {
        guard let other, let height = ladder(other).first?.height, height > ladder(info).first?.height ?? 0
        else { return info }
        return info.takingVideoFiles(of: other)
    }

    private mutating func add(_ route: (any StreamRoute)?, else reason: String) {
        if let route { routes.append(route) } else { leftOut.append(reason) }
    }
}
