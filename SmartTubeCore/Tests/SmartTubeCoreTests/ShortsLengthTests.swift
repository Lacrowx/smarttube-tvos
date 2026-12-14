import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Shorts length rule")
struct ShortsLengthTests {

    @Test("up to 180 s fits a Short; unknown length answers as asked")
    func fits() {
        #expect(ShortsLength.fits(180, unknown: false))
        #expect(!ShortsLength.fits(181, unknown: true))
        #expect(ShortsLength.fits(nil, unknown: true))
        #expect(!ShortsLength.fits(nil, unknown: false))
    }

    @Test("#shorts search keeps flagged videos and short ones, flags them, drops the rest")
    func shortsFromSearch() {
        let videos = [
            Video(id: "flagged", title: "", channelTitle: "", isShort: true),
            Video(id: "short", title: "", channelTitle: "", duration: 45),
            Video(id: "long", title: "", channelTitle: "", duration: 600),
            Video(id: "unknown", title: "", channelTitle: ""),
        ]

        let (shorts, dropped) = InnerTubeAPI.shortsFromSearch(videos, label: "test")

        #expect(shorts.map(\.id) == ["flagged", "short"])
        #expect(shorts.map(\.isShort) == [true, true])
        #expect(dropped.map(\.id) == ["long", "unknown"])
    }
}
