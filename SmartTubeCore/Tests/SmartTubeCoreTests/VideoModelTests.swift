import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - VideoModelTests

@Suite("Video Model")
struct VideoModelTests {

    @Test func formattedDurationMinutesSeconds() {
        let video = Video(id: "test", title: "Test", channelTitle: "Channel", duration: 125)
        #expect(video.formattedDuration == "2:05")
    }

    @Test func formattedDurationWithHours() {
        let video = Video(id: "test", title: "Test", channelTitle: "Channel", duration: 3661)
        #expect(video.formattedDuration == "1:01:01")
    }

    @Test func formattedDurationNil() {
        let video = Video(id: "test", title: "Test", channelTitle: "Channel")
        #expect(video.formattedDuration == "")
    }

    @Test func formattedViewCountThousands() {
        let video = Video(id: "v", title: "T", channelTitle: "C", viewCount: 1_500)
        #expect(video.formattedViewCount == "1.5K views")
    }

    @Test func liveStreamCountsViewers() {
        let video = Video(id: "v", title: "T", channelTitle: "C", viewCount: 1_500, isLive: true)
        #expect(video.formattedViewCount == "1.5K watching")
    }

    @Test func formattedViewCountBillions() {
        let video = Video(id: "1", title: "T", channelTitle: "C", viewCount: 1_400_000_000)
        #expect(video.formattedViewCount == "1.4B views")
    }

    @Test func formattedViewCountMillions() {
        let video = Video(id: "v", title: "T", channelTitle: "C", viewCount: 2_000_000)
        #expect(video.formattedViewCount == "2M views")
    }

    @Test(
        "View counts are shortened the way each language does",
        arguments: [
            ("en", 118_400_000, "118M"), ("de", 1_500_000, "1,5\u{A0}Mio."), ("ja", 15_000, "1.5万"),
            ("es", 2_000_000, "2\u{A0}M"),
        ])
    func shortCount(language: String, count: Int, text: String) {
        #expect(Video.shortCount(count, in: Locale(identifier: language)) == text)
    }

    @Test func highQualityThumbnailURL() {
        let video = Video(id: "dQw4w9WgXcQ", title: "T", channelTitle: "C")
        #expect(video.highQualityThumbnailURL == URL(string: "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"))
    }

    @Test func videoHashableAndEquatable() {
        let v1 = Video(id: "abc", title: "A", channelTitle: "X")
        let v2 = Video(id: "abc", title: "A", channelTitle: "X")
        let v3 = Video(id: "xyz", title: "B", channelTitle: "Y")
        #expect(v1 == v2)
        #expect(v1 != v3)
    }
}
