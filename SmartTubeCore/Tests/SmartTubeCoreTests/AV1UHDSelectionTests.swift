import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - AV1UHDSelectionTests
//
// tvOS "4K via AV1" opt-in: VisionOS HLS tops out at 1080p H.264 on Apple TVs without
// VP9, so the player can pick an AV1 adaptive format above 1080p instead.

@Suite("AV1 UHD selection")
struct AV1UHDSelectionTests {

    private func format(
        _ height: Int, _ mime: String, fps: Int = 30, bitrate: Int? = nil, hasURL: Bool = true
    )
        -> VideoFormat
    {
        VideoFormat(
            label: "\(height)p", width: height * 16 / 9, height: height, fps: fps, mimeType: mime,
            url: hasURL ? URL(string: "https://example.invalid/\(height)/\(mime.hashValue)") : nil,
            bitrate: bitrate)
    }

    private func info(_ formats: [VideoFormat]) -> PlayerInfo {
        PlayerInfo(
            video: Video(id: "test", title: "Test", channelTitle: "Channel"),
            formats: formats, hlsURL: nil, dashURL: nil, captionTracks: [], trackingURLs: nil, endCards: [])
    }

    private let av1 = #"video/mp4; codecs="av01.0.13M.08""#
    private let h264 = #"video/mp4; codecs="avc1.640028""#
    private let vp9 = #"video/webm; codecs="vp9""#

    @Test("AV1 ladder keeps one format per height from 480p up to the cap, tallest first")
    func av1Ladder() {
        let playerInfo = info([
            format(2160, av1, fps: 30), format(2160, av1, fps: 60), format(1440, av1), format(1080, av1),
            format(720, av1), format(480, av1), format(360, av1), format(2160, h264), format(1080, av1, hasURL: false),
        ])
        let ladder = playerInfo.av1VideoLadder(maximumHeight: 1440)
        #expect(ladder.map(\.height) == [1440, 1080, 720, 480])
        #expect(playerInfo.av1VideoLadder(maximumHeight: nil).first?.fps == 60)
    }

    @Test("on an SDR display the SDR format of each height is kept, even when HDR has more bitrate")
    func av1LadderWithoutHDR() {
        let hdr = #"video/mp4; codecs="av01.0.13M.10.0.110.09.16.09.0""#
        let playerInfo = info([
            format(2160, hdr, fps: 60, bitrate: 30_000_000), format(2160, av1, fps: 60, bitrate: 20_000_000),
            format(1440, hdr, fps: 60),
        ])
        let ladder = playerInfo.av1VideoLadder(maximumHeight: nil, allowsHDR: false)
        #expect(ladder.map(\.height) == [2160])
        #expect(ladder.first?.mimeType == av1)
        #expect(playerInfo.av1VideoLadder(maximumHeight: nil).first?.mimeType == hdr)
    }

    @Test("the H.264 ladder leaves out files with sound, and those without an address")
    func h264Ladder() {
        let muxed = #"video/mp4; codecs="avc1.42001E, mp4a.40.2""#
        let playerInfo = info([
            format(1080, h264), format(1080, h264, fps: 60), format(720, h264, hasURL: false), format(360, muxed),
            format(240, h264), format(144, h264), format(2160, av1),
        ])
        #expect(playerInfo.h264VideoLadder(maximumHeight: nil).map(\.height) == [1080, 240])
        #expect(playerInfo.h264VideoLadder(maximumHeight: nil).first?.fps == 60)
        #expect(playerInfo.h264VideoLadder(maximumHeight: 720).map(\.height) == [240])
    }

    @Test("without a cap the ladders end at 4K, whatever the video's shape")
    func laddersEndAt4K() {
        let vertical4K = VideoFormat(
            label: "2160p", width: 2160, height: 3840, fps: 30, mimeType: av1,
            url: URL(string: "https://example.invalid/vertical"))
        let playerInfo = info([
            format(4320, av1), vertical4K, format(1440, av1), format(4320, vp9), format(2160, vp9),
        ])
        #expect(playerInfo.av1VideoLadder(maximumHeight: nil).map(\.height) == [3840, 1440])
        #expect(playerInfo.vp9VideoLadder(hdr: false, maximumHeight: nil).map(\.height) == [2160])
    }
}
