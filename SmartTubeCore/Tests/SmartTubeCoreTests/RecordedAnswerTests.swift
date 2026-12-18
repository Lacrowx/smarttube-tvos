import Foundation
import Testing

@testable import SmartTubeCore

/// What the app reads from answers YouTube really sent (`Fixtures/`, made by `just fixture`): when a
/// parser change loses a field, or a newer recording has moved one, it shows here.
@Suite("Recorded YouTube answers")
struct RecordedAnswerTests {
    private let journal = ResponseJournal(folder: nil)

    private func api(_ fixture: String) throws -> InnerTubeAPI {
        try answeringAPI(journal, fixture: fixture)
    }

    private func expectNoProblem() {
        #expect(journal.entries.count == 1)
        #expect(journal.entries.compactMap(\.problem) == [])
    }

    @Test("Home, signed out: YouTube sends no videos, which is no parser problem")
    func homeSignedOut() async throws {
        let rows = try await api("home-signed-out").fetchHomeRows()

        #expect(rows.flatMap(\.videos).isEmpty)
        expectNoProblem()
    }

    @Test("Search: videos, Shorts, a live stream and a channel")
    func search() async throws {
        let results = try await api("search").search(query: "q")

        #expect(results.videos.count == 37)
        #expect(results.videos.filter(\.isShort).count == 10)
        #expect(results.channels.map(\.id) == ["UCchannel000000000000001"])
        #expect(results.nextPageToken == "token KY")
        let video = try #require(results.videos.first)
        #expect(video.id == "video000001")
        #expect(video.title == "text H")
        #expect(video.channelTitle == "text V")
        #expect(video.channelId == "UCchannel000000000000002")
        #expect(video.duration == 507)
        #expect(video.viewCount == 2_490_682)
        #expect(video.publishedTimeText == "1 year ago")
        let live = try #require(results.videos.first { $0.isLive })
        #expect(live.viewCount == 1_701)
        #expect(live.duration == nil)
        expectNoProblem()
    }

    @Test("Shorts: every result is a Short")
    func shorts() async throws {
        let shorts = try await api("shorts-search").fetchShorts()

        #expect(shorts.videos.count == 29)
        #expect(shorts.videos.allSatisfy { $0.isShort })
        #expect(shorts.nextPageToken == "token JV")
        expectNoProblem()
    }

    @Test("Channel page: the header and the Home tab's videos")
    func channel() async throws {
        let (channel, home) = try await api("channel").fetchChannel(channelId: "UCx")

        #expect(channel.id == "UCchannel000000000000001")
        #expect(channel.title == "name F")
        #expect(channel.thumbnailURL != nil)
        #expect(channel.bannerURL != nil)
        #expect(home.videos.count == 6)
        let video = try #require(home.videos.first)
        #expect(video.channelTitle == "name F")
        #expect(video.thumbnailURL?.absoluteString == "https://i.ytimg.com/vi/video000002/hq720.jpg")
        #expect(video.duration == 110)
        #expect(video.viewCount == 654_000)
        #expect(video.publishedTimeText == "5 months ago")
        expectNoProblem()
    }

    @Test("A channel's Videos tab: the cards name no channel, so their first row is the views and the date")
    func channelVideos() async throws {
        let page = try await api("channel-videos").fetchChannelVideos(channelId: "UCx")

        #expect(page.videos.map(\.channelTitle) == ["", "", ""])
        #expect(page.videos.map(\.viewCount) == [365_000, 21_000, 14_000])
        #expect(page.videos.map(\.publishedTimeText) == ["1 month ago", "1 month ago", "1 month ago"])
        #expect(page.videos.map(\.duration) == [1_681, 280, 7_482])
        #expect(page.nextPageToken == "token AV")
        expectNoProblem()
    }

    @Test("Playlist")
    func playlist() async throws {
        let playlist = try await api("playlist").fetchPlaylistVideos(playlistId: "PL1")

        #expect(playlist.videos.map(\.duration) == [59, 222, 673])
        #expect(playlist.videos.map(\.viewCount) == [4_400_000, 2_300_000, 1_800_000])
        #expect(playlist.videos.map(\.channelTitle) == ["text AM", "text AM", "text AM"])
        #expect(playlist.videos.map(\.publishedTimeText) == ["7 years ago", "7 years ago", "7 years ago"])
        expectNoProblem()
    }

    @Test("Below the video: its details, the related videos and where the comments are")
    func next() async throws {
        let info = try await api("next").fetchNextInfo(videoId: "v")

        #expect(info.title == "text C")
        #expect(info.description == "content BH")
        #expect(info.likeCount == 111_010)
        #expect(info.isSubscribed == false)
        #expect(info.commentsContinuation == "token DS")
        #expect(info.relatedVideos.map(\.duration) == [516, 1_402, 1_853])
        #expect(info.relatedVideos.map(\.viewCount) == [1_500_000, 2_800_000, 90_000_000])
        #expect(info.relatedVideos.map(\.publishedTimeText) == ["10 days ago", "9 years ago", "2 years ago"])
        #expect(info.relatedVideos.allSatisfy { !$0.channelTitle.isEmpty && $0.channelId != nil })
        #expect(journal.entries.compactMap(\.problem) == [])
    }

    @Test("Comments, one from a channel without a handle")
    func comments() async throws {
        let page = try await api("comments").fetchMoreComments(continuation: "t")

        #expect(page.comments.map(\.author) == ["@handle1", "", "@handle2"])
        #expect(page.comments.map(\.likeCount) == ["2.7K", "2K", "784"])
        #expect(page.comments.map(\.replyCount) == ["21", "16", "12"])
        #expect(page.comments.map(\.publishedTime) == ["7 years ago", "2 years ago", "7 years ago"])
        #expect(page.comments.allSatisfy { !$0.text.isEmpty && $0.repliesContinuation != nil })
        #expect(page.continuation == "token BP")
    }

    @Test("Player answers with stream addresses, up to 4K")
    func playable() async throws {
        let vr = try await api("player-androidvr").fetchPlayerInfo(videoId: "v", client: .androidVR)
        let vision = try await api("player-visionos").fetchPlayerInfo(videoId: "v", client: .visionOS)

        #expect(vr.formats.count == 29)
        #expect(vision.formats.count == 32)
        #expect(vr.hlsURL == nil)
        #expect(vision.hlsURL != nil)
        for info in [vr, vision] {
            #expect(info.formats.allSatisfy { $0.url != nil })
            #expect(info.formats.map(\.height).max() == 2160)
            #expect(info.video.duration == 635)
            #expect(info.video.viewCount == 41_852_307)
            #expect(info.captionTracks.map(\.id) == ["a.en"])
            #expect(info.captionTracks.map(\.isAutoGenerated) == [true])
            #expect(info.trackingURLs != nil)
        }
    }

    @Test("Player answers that list formats without addresses count as unavailable")
    func withoutAddresses() async throws {
        await #expect(throws: APIError.self) {
            try await api("player-ios").fetchPlayerInfo(videoId: "v", client: .iOS)
        }
        await #expect(throws: APIError.self) {
            try await api("player-android").fetchPlayerInfo(videoId: "v", client: .android)
        }
    }
}
