import Foundation
import Testing

@testable import SmartTubeCore

/// The journal reports an answer that links to items although its feed came out empty. Links beside
/// the feed don't count, or an ordinary empty page would look like one the parser can't read.
@Suite("An empty feed next to other links is no problem")
struct FeedWithoutItemsTests {
    private let journal = ResponseJournal(folder: nil)

    @Test("a channel whose Home tab has only a trailer")
    func trailerOnly() async throws {
        let api = answeringAPI(
            journal,
            answer:
                #"{"contents":{"itemSectionRenderer":{"contents":[{"channelVideoPlayerRenderer":{"videoId":"trailervide","title":{"runs":[{"text":"Trailer"}]}}}]}}}"#
        )
        let (_, home) = try await api.fetchChannel(channelId: "UCx")

        #expect(home.videos.isEmpty)
        #expect(journal.entries.compactMap(\.problem) == [])
    }

    @Test("a guide that links to the account's own channel, without subscriptions")
    func ownChannelOnly() async throws {
        let api = answeringAPI(
            journal,
            answer:
                #"{"items":[{"guideAccountEntryRenderer":{"navigationEndpoint":{"browseEndpoint":{"browseId":"UCown"}}}}]}"#
        )

        #expect(try await api.fetchSubscribedChannels().isEmpty)
        #expect(journal.entries.compactMap(\.problem) == [])
    }

    @Test(
        "a channel whose Home tab has only playlists",
        arguments: [
            #"{"lockupViewModel":{"contentType":"LOCKUP_CONTENT_TYPE_PLAYLIST","rendererContext":{"commandContext":{"onTap":{"innertubeCommand":{"watchEndpoint":{"videoId":"firstvideo1","playlistId":"PLx"}}}}}}}"#,
            #"{"gridPlaylistRenderer":{"playlistId":"PLx","navigationEndpoint":{"watchEndpoint":{"videoId":"firstvideo1","playlistId":"PLx"}}}}"#,
        ])
    func playlistsOnly(card: String) async throws {
        let api = answeringAPI(journal, answer: #"{"contents":[\#(card)]}"#)
        let (_, home) = try await api.fetchChannel(channelId: "UCx")

        #expect(home.videos.isEmpty)
        #expect(journal.entries.compactMap(\.problem) == [])
    }

    @Test("a library without playlists of its own, but with videos and the built-in lists")
    func builtInPlaylistsOnly() async throws {
        let api = answeringAPI(
            journal,
            answer:
                #"{"contents":[{"tileRenderer":{"contentType":"TILE_CONTENT_TYPE_VIDEO","onSelectCommand":{"watchEndpoint":{"videoId":"watchedvide","playlistId":"PLsomeones"}},"menu":{"playlistEditEndpoint":{"playlistId":"WL"}}}},{"button":{"browseEndpoint":{"browseId":"VLLL"}}}]}"#
        )

        #expect(try await api.fetchUserPlaylists().map(\.id) == ["WL"])
        #expect(journal.entries.compactMap(\.problem) == [])
    }

    @Test("a signed-in Home whose every tile is dropped is reported")
    func emptiedHome() async throws {
        let api = answeringAPI(
            journal,
            answer:
                #"{"contents":[{"tileRenderer":{"contentType":"TILE_CONTENT_TYPE_RENAMED","onSelectCommand":{"watchEndpoint":{"videoId":"droppedvide"}}}}]}"#
        )

        #expect(try await api.fetchHomeRows().allSatisfy(\.videos.isEmpty))
        #expect(journal.entries.compactMap(\.problem) == ["held 1 items, parser found none"])
    }

    @Test("items the parser doesn't know still count")
    func unknownItems() async throws {
        let api = answeringAPI(journal, answer: #"{"contents":[{"newKindOfRenderer":{"videoId":"unknownvide"}}]}"#)

        _ = try await api.fetchChannelVideos(channelId: "UCx")
        #expect(journal.entries.compactMap(\.problem) == ["held 1 items, parser found none"])
    }
}
