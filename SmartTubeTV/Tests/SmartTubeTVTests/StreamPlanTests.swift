import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// Which streams are tried for an answer, by their log labels, and why the others are left out.

@Suite("The streams tried for an answer")
@MainActor
struct StreamPlanTests {
    /// A stream an answer can have.
    enum Stream: Sendable {
        case hls, h264, h264SABR, h264Rqh, progressive, progressiveSABR, audio, dubbedAudio, surroundAudio
        case av1(Int), av1HDR(Int), vp9(Int), vp9HDR(Int)
    }

    private func answer(_ streams: [Stream]) throws -> PlayerInfo {
        var hls: URL?
        var formats: [VideoFormat] = []
        func add(_ height: Int, _ codec: String, _ path: String) throws {
            formats.append(ScriptedMedia.video(height, codec: codec, url: try ScriptedMedia.remote(path)))
        }
        for stream in streams {
            switch stream {
            case .hls: hls = try ScriptedMedia.remote("master.m3u8")
            case .h264: try add(1080, "video/mp4; codecs=\"avc1.640028\"", "h264")
            case .h264SABR: try add(1080, "video/mp4; codecs=\"avc1.640028\"", "h264?c=TVHTML5")
            case .h264Rqh: try add(1080, "video/mp4; codecs=\"avc1.640028\"", "h264?rqh=1")
            case .progressive: try add(360, "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"", "muxed")
            case .progressiveSABR: try add(360, "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"", "muxed?c=TVHTML5")
            case .audio: formats.append(ScriptedMedia.audio(url: try ScriptedMedia.remote("audio")))
            case .dubbedAudio:
                var dub = ScriptedMedia.audio(url: try ScriptedMedia.remote("dub"))
                dub.isOriginalAudio = false
                formats.append(dub)
            case .surroundAudio: formats.append(ScriptedMedia.surroundAudio(url: try ScriptedMedia.remote("ec-3")))
            case .av1(let height): try add(height, "video/mp4; codecs=\"av01.0.12M.08\"", "av1-\(height)")
            case .av1HDR(let height):
                try add(height, "video/mp4; codecs=\"av01.0.13M.10.0.110.09.16.09.0\"", "av1-hdr-\(height)")
            case .vp9(let height): try add(height, "video/webm; codecs=\"vp9\"", "vp9-\(height)")
            case .vp9HDR(let height): try add(height, "video/webm; codecs=\"vp9.2\"", "vp9-hdr-\(height)")
            }
        }
        return PlayerInfo(
            video: PlaybackFixtures.video("v"), formats: formats, hlsURL: hls, dashURL: nil, captionTracks: [],
            trackingURLs: nil, endCards: [])
    }

    private func conditions(
        upTo height: Int? = nil, hdr: Bool = true, codecs: [VideoCodec] = [.av1, .vp9], blocked: Bool = false
    ) -> StreamPlan.Conditions {
        StreamPlan.Conditions(
            maximumHeight: height, compositionHeight: height ?? 2160, allowsHDR: hdr, codecs: codecs,
            minimumUHDHeight: blocked ? 0 : 1081)
    }

    private func labels(_ plan: StreamPlan) -> [String] { plan.routes.map(\.route.description) }

    struct AnswerCase: Sendable {
        let client: FallbackSource
        let streams: [Stream]
        var progressive = true
        let tried: [String]
        var leftOut: [String] = []
    }

    nonisolated private static let answers: [AnswerCase] = [
        // HLS first, then the separate files, then HLS that came meanwhile, the 360p file last.
        AnswerCase(
            client: .iOS, streams: [.hls, .h264, .audio, .progressive],
            tried: ["iOS[1]/HLS", "iOS[1]", "iOS[1]/HLS-late", "iOS[1]/muxed"]),
        AnswerCase(
            client: .iOS, streams: [.h264, .audio, .progressive], progressive: false,
            tried: ["iOS[1]", "iOS[1]/HLS-late"]),
        AnswerCase(client: .iOS, streams: [.h264, .progressive], tried: ["iOS[1]/muxed"]),
        AnswerCase(
            client: .iOS, streams: [.hls, .h264Rqh, .audio], tried: ["iOS[1]/HLS"],
            leftOut: ["composition: rqh=1"]),
        AnswerCase(client: .androidVR, streams: [.h264Rqh, .audio], tried: ["AndroidVR[1]"]),
        AnswerCase(
            client: .androidVR, streams: [.h264SABR, .audio, .progressiveSABR], tried: [],
            leftOut: ["composition: SABR", "progressive file: SABR"]),
        AnswerCase(client: .visionOS, streams: [], tried: []),
    ]

    @Test("A client's answer", arguments: answers)
    func clientAnswer(_ example: AnswerCase) throws {
        let plan = StreamPlan(
            try answer(example.streams), StreamAttempt(example.client, .cascade(pass: 1)),
            progressive: example.progressive, conditions: conditions())
        #expect(labels(plan) == example.tried)
        #expect(plan.leftOut == example.leftOut)
    }

    @Test("The codecs are tried in their order, AV1 only when it brings more than 1080p")
    func codecs() throws {
        let info = try answer([.hls, .av1(2160), .av1(1080), .audio])
        func tried(_ codecs: [VideoCodec], upTo height: Int? = nil) -> [String] {
            labels(StreamPlan(visionOS: info, conditions: conditions(upTo: height, codecs: codecs))).filter {
                !$0.hasSuffix("HLS-late") && $0 != "VisionOS"
            }
        }
        #expect(tried([.av1, .vp9]) == ["VisionOS/AV1", "VisionOS/HLS"])
        #expect(tried([.vp9]) == ["VisionOS/HLS"])
        #expect(tried([.av1], upTo: 1440) == [])
        #expect(tried([.av1, .vp9], upTo: 1080) == ["VisionOS/HLS"])
    }

    @Test("Separate files play in the language picked in Settings, else in the original")
    func audioLanguage() throws {
        var info = try answer([.h264, .audio, .dubbedAudio])
        info.formats[1].isOriginalAudio = true
        info.formats[2].audioLanguage = "de"
        let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
        func file(in language: String?) -> String? {
            vm.settings.preferredAudioLanguage = language
            let plan = StreamPlan(
                info, StreamAttempt(.iOS, .cascade(pass: 1)), progressive: false,
                conditions: vm.planConditions(for: vm.session))
            return plan.routes.lazy.compactMap { $0 as? CompositionRoute }.first?.audio.lastPathComponent
        }
        #expect(file(in: "de") == "dub")
        #expect(file(in: "fr") == "audio")
        #expect(file(in: nil) == "audio")
    }

    @Test("AV1 that only comes in HDR needs a display that shows it", arguments: [true, false])
    func hdrOnly(displayShowsHDR: Bool) throws {
        let plan = StreamPlan(
            visionOS: try answer([.av1HDR(2160), .audio]), conditions: conditions(hdr: displayShowsHDR, codecs: [.av1]))
        #expect(labels(plan) == (displayShowsHDR ? ["VisionOS/AV1"] : []))
        #expect(plan.leftOut == (displayShowsHDR ? [] : ["no AV1 above 1080p"]))
    }

    @Test("VP9 goes before AV1 where it has the better picture, or its stream the language menu")
    func vp9First() throws {
        func first(_ streams: [Stream], hdr: Bool = true) throws -> String? {
            labels(StreamPlan(visionOS: try answer([.hls, .audio] + streams), conditions: conditions(hdr: hdr))).first
        }
        #expect(try first([.vp9(2160), .av1(2160)]) == "VisionOS/AV1")
        #expect(try first([.vp9HDR(2160), .av1HDR(2160)]) == "VisionOS/AV1")
        #expect(try first([.vp9HDR(2160), .av1(2160)]) == "VisionOS/HLS")
        #expect(try first([.vp9HDR(2160), .av1(2160)], hdr: false) == "VisionOS/AV1")
        #expect(try first([.vp9(2160), .av1(1440)]) == "VisionOS/HLS")
        #expect(try first([.vp9(2160), .av1(2160), .dubbedAudio]) == "VisionOS/HLS")
    }

    @Test("After a network block any height plays: the best picture first, HDR where the display shows it")
    func signedIn() throws {
        let hdrInVP9 = try answer([.av1(1080), .vp9(1080), .vp9HDR(1080), .audio])
        let both = try answer([.av1(1080), .vp9(1080), .audio])
        func tried(
            _ info: PlayerInfo, hdr: Bool = true, codecs: [VideoCodec] = [.av1, .vp9], blocked: Bool = true
        ) -> [String] {
            labels(StreamPlan(signedIn: info, conditions: conditions(hdr: hdr, codecs: codecs, blocked: blocked)))
        }
        #expect(tried(hdrInVP9) == ["TVSignIn/VP9 HDR", "TVSignIn/VP9", "VisionOS/AV1"])
        #expect(tried(both) == ["VisionOS/AV1", "TVSignIn/VP9"])
        #expect(tried(hdrInVP9, hdr: false) == ["VisionOS/AV1", "TVSignIn/VP9"])
        #expect(tried(hdrInVP9, hdr: false, codecs: [.vp9]) == ["TVSignIn/VP9"])
        // The regular stream is there and has 1080p as well.
        #expect(tried(both, blocked: false) == [])
    }

    @Test("Surround sound plays with the best picture first, at any height, HDR where the display shows it")
    func surroundSound() throws {
        let info = try answer([.av1(1080), .vp9(1080), .vp9HDR(1080), .audio, .surroundAudio])
        func tried(_ codecs: [VideoCodec], hdr: Bool = true) -> [String] {
            var conditions = conditions(hdr: hdr, codecs: codecs)
            conditions.audioChannels = 6
            return labels(StreamPlan(surroundSound: info, conditions: conditions))
        }
        #expect(
            tried([.av1, .vp9]) == ["TVSignIn/VP9 HDR surround", "TVSignIn/VP9 surround", "TVSignIn/AV1 surround"])
        #expect(tried([.av1, .vp9], hdr: false) == ["TVSignIn/AV1 surround", "TVSignIn/VP9 surround"])
        #expect(tried([.vp9], hdr: false) == ["TVSignIn/VP9 surround"])
    }

    @Test("No surround streams for a stereo output or an answer with stereo only")
    func noSurroundSound() throws {
        var surround = conditions()
        surround.audioChannels = 6
        let cases = [
            (try answer([.vp9(2160), .audio, .surroundAudio]), conditions()),
            (try answer([.vp9(2160), .audio]), surround),
        ]
        for (info, conditions) in cases {
            let plan = StreamPlan(surroundSound: info, conditions: conditions)
            #expect(plan.routes.isEmpty)
            #expect(plan.leftOut == ["no surround sound for \(conditions.audioChannels) channels"])
        }
    }

    @Test("A dubbed video's stereo streams play, which keep its language menu")
    func dubbedSurroundSound() throws {
        var conditions = conditions()
        conditions.audioChannels = 6
        let info = try answer([.vp9(2160), .audio, .dubbedAudio, .surroundAudio])
        let plan = StreamPlan(surroundSound: info, conditions: conditions)

        #expect(plan.routes.isEmpty)
        #expect(plan.leftOut == ["dubbed: the stereo streams have the language menu"])
    }

    @Test("Surround sound takes the regular answer's picture only where that is taller")
    func surroundSoundWithTallerPicture() throws {
        var conditions = conditions(hdr: false)
        conditions.audioChannels = 6
        func picture(_ regular: [Stream], upTo height: Int? = nil) throws -> [String] {
            conditions.maximumHeight = height
            let plan = StreamPlan(
                surroundSound: try answer([.vp9(1440), .av1(1440), .audio, .surroundAudio]),
                beside: try answer(regular + [.audio]), conditions: conditions)
            #expect(
                plan.routes.allSatisfy {
                    ($0 as? WebMRoute)?.info.surroundSoundFormat(upToChannels: 6) != nil
                        || ($0 as? AV1Route)?.info.surroundSoundFormat(upToChannels: 6) != nil
                })
            return plan.routes.map { route in
                let info = (route as? WebMRoute)?.info ?? (route as? AV1Route)?.info
                return "\(route.route) \(info?.formats.map(\.height).max() ?? 0)"
            }
        }
        #expect(try picture([.vp9(2160), .av1(2160)]) == ["TVSignIn/AV1 surround 2160", "TVSignIn/VP9 surround 2160"])
        #expect(try picture([.vp9(2160)]) == ["TVSignIn/VP9 surround 2160", "TVSignIn/AV1 surround 1440"])
        #expect(try picture([.vp9(1080)]) == ["TVSignIn/AV1 surround 1440", "TVSignIn/VP9 surround 1440"])
        #expect(
            try picture([.vp9(2160)], upTo: 1440) == ["TVSignIn/AV1 surround 1440", "TVSignIn/VP9 surround 1440"])
    }
}
