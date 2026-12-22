import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// YouTube's playlist rounds 29.97 to 30; the video's files have the exact rate.
@Suite("Exact frame rate of an HLS stream", .timeLimit(.minutes(1)))
@MainActor
struct HLSFrameRateTests {
    private let player = ScriptedPlayer(items: [], decoding: [.vp9])

    private func box(_ type: String, _ body: [UInt8]) -> [UInt8] { be32(UInt32(body.count + 8)) + type.utf8 + body }

    private func be32(_ values: UInt32...) -> [UInt8] {
        values.flatMap { value in [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) } }
    }

    /// The start of a DASH file with 30000/1001 frames a second.
    private var file: Data {
        let header = box("trak", box("mdia", box("mdhd", be32(0, 0, 0, 30_000, 0))))
        let index = box("sidx", be32(0, 1, 30_000, 0, 0, 1, 1000, 30_000, 0))
        let fragment = box("moof", box("traf", box("tfhd", be32(0x8, 1, 1001))))
        return Data(box("moov", header) + index + fragment)
    }

    private func video(_ height: Int, fps: Int) throws -> VideoFormat {
        var format = ScriptedMedia.h264(height, url: try ScriptedMedia.remote("\(height).mp4"))
        format.fps = fps
        return format
    }

    private func prepare(isLive: Bool = false) async throws -> PreparedStream {
        var video = PlaybackFixtures.video("rate")
        video.isLive = isLive
        let playlist = try ScriptedMedia.remote("master.m3u8")
        let info = PlayerInfo(
            video: video, formats: try [self.video(1080, fps: 30), self.video(360, fps: 30), self.video(144, fps: 15)],
            hlsURL: playlist, dashURL: nil, captionTracks: [], trackingURLs: nil, endCards: [])
        return try await HLSRoute(attempt: StreamAttempt(.visionOS, .firstChoice), info: info, playlist: playlist)
            .prepare(for: player.vm.session, in: player.vm.routeContext)
    }

    @Test("It comes from the smallest file with the full rate")
    func fromTheFile() async throws {
        player.http.answer(try ScriptedMedia.remote("360.mp4"), status: 206, with: file)
        let stream = try await prepare()

        #expect(stream.hls?.policy.exactFrameRate == 30_000.0 / 1001)
        #expect(player.http.requests.map(\.url.lastPathComponent).sorted() == ["360.mp4", "master.m3u8"])
    }

    @Test("A stream whose file isn't served keeps the rounded one")
    func fileNotServed() async throws {
        #expect(try await prepare().hls?.policy.exactFrameRate == nil)
    }

    @Test("A live stream's files aren't asked: they have no index")
    func live() async throws {
        _ = try await prepare(isLive: true)
        #expect(player.http.requests.map(\.url.lastPathComponent) == ["master.m3u8"])
    }
}
