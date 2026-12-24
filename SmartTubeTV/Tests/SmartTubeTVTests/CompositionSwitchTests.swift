import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("The files of a picked quality")
@MainActor
struct CompositionSwitchTests {
    private static let h264 = "video/mp4; codecs=\"avc1.640028\""
    private static let av1 = "video/mp4; codecs=\"av01.0.12M.08\""

    private func answer(_ videos: [(height: Int, path: String)], audio: String? = "audio") throws -> PlayerInfo {
        var formats = try videos.map {
            ScriptedMedia.video($0.height, codec: Self.h264, url: try ScriptedMedia.remote($0.path))
        }
        if let audio { formats.append(ScriptedMedia.audio(url: try ScriptedMedia.remote(audio))) }
        return PlayerInfo(
            video: PlaybackFixtures.video("v"), formats: formats, hlsURL: nil, dashURL: nil, captionTracks: [],
            trackingURLs: nil, endCards: [])
    }

    /// The menu's entry, from another client's answer.
    private func menuEntry(_ height: Int, codec: String = h264) throws -> VideoFormat {
        ScriptedMedia.video(height, codec: codec, url: try ScriptedMedia.remote("menu-\(height)"))
    }

    private func result(
        _ format: VideoFormat?, upTo height: Int? = nil, in info: PlayerInfo, codecs: [VideoCodec] = [.av1, .vp9]
    ) -> String {
        switch CompositionSwitch(
            to: format, upTo: height, in: info, codecs: codecs, audioChannels: 2, audioLanguage: nil, server: nil)
        {
        case .files(let files): files.video.lastPathComponent
        case .stalls: "stalls"
        case .missing(let reason): reason
        }
    }

    @Test("The playing answer's file comes first, the menu's only where the answer has none that low")
    func whichFile() throws {
        let info = try answer([(1080, "1080"), (720, "720")])
        #expect(result(nil, in: info) == "1080")
        #expect(result(try menuEntry(720), in: info) == "720")
        #expect(result(try menuEntry(1440), in: info) == "1080")
        #expect(result(try menuEntry(480), in: info) == "menu-480")
        #expect(result(try menuEntry(480, codec: "video/webm; codecs=\"vp9\""), in: info) == "No adaptive video URL")
    }

    @Test("Auto takes the best file the device decodes, up to the display's height")
    func auto() throws {
        var info = try answer([(1080, "1080"), (720, "720")])
        info.formats.append(try menuEntry(2160, codec: Self.av1))
        #expect(result(nil, in: info) == "menu-2160")
        #expect(result(nil, in: info, codecs: [.vp9]) == "1080")
        #expect(result(nil, upTo: 1080, in: info) == "1080")
        #expect(result(nil, upTo: 720, in: info) == "720")
    }

    @Test("A picked entry the device can't decode isn't played either")
    func undecodablePick() throws {
        let info = try answer([(1080, "1080")])
        #expect(result(try menuEntry(480, codec: Self.av1), in: info) == "menu-480")
        #expect(result(try menuEntry(480, codec: Self.av1), in: info, codecs: [.vp9]) == "No adaptive video URL")
    }

    @Test("The menu of separate files offers what the device decodes", arguments: [true, false])
    func menu(decodesAV1: Bool) throws {
        var info = try answer([(1080, "1080")])
        info.formats.append(try menuEntry(2160, codec: Self.av1))
        let environment = PlaybackEnvironment(decoders: VideoDecoders(vp9: { true }, av1: { decodesAV1 }))
        #expect(environment.qualityMenu(of: info).map(\.height) == (decodesAV1 ? [2160, 1080] : [1080]))
    }

    @Test("Nothing to play, or files the server would leave open")
    func noFiles() throws {
        #expect(result(nil, in: try answer([])) == "No adaptive video URL")
        #expect(result(nil, in: try answer([(720, "720")], audio: nil)) == "No adaptive audio URL")
        #expect(result(nil, in: try answer([(720, "720?rqh=1")])) == "stalls")
        #expect(result(nil, in: try answer([(720, "720")], audio: "audio?rqh=1")) == "stalls")
    }

    @Test("The files play in the language picked in Settings")
    func pickedLanguage() throws {
        var info = try answer([(720, "720")])
        var dub = ScriptedMedia.audio(url: try ScriptedMedia.remote("dub"))
        (dub.audioLanguage, dub.isOriginalAudio) = ("de", false)
        info.formats.append(dub)
        let switched = CompositionSwitch(
            to: nil, upTo: nil, in: info, codecs: [.av1, .vp9], audioChannels: 2, audioLanguage: "de", server: nil)
        guard case .files(let files) = switched else {
            Issue.record("no files: \(switched)")
            return
        }
        #expect(files.audio.lastPathComponent == "dub")
    }

    @Test("Through the playing stream's server, the files say the user agent it sends")
    func serversUserAgent() throws {
        let server = IPv4StreamServer(headers: StreamHeaders(userAgent: "the route's"), http: ScriptedMediaHTTP())
        let switched = CompositionSwitch(
            to: nil, upTo: nil, in: try answer([(720, "720")]), codecs: [.av1, .vp9], audioChannels: 2,
            audioLanguage: nil,
            server: server)
        guard case .files(let files) = switched else {
            Issue.record("no files: \(switched)")
            return
        }
        #expect(files.userAgent == "the route's")
        #expect(files.server === server)
    }
}
