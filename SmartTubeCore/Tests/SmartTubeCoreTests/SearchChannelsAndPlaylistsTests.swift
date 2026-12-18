import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - SearchChannelsAndPlaylistsTests
//
// The Type filter's Channel and Playlist options answer with channelRenderer and playlist
// lockupViewModel items only. Search kept videos alone, so those searches showed nothing.

@Suite("Search results: channels and playlists")
@MainActor
struct SearchChannelsAndPlaylistsTests {

    /// Shaped like YouTube's WEB search answer (2026-12), trimmed to the fields read.
    private let response = """
        {"contents": {"twoColumnSearchResultsRenderer": {"primaryContents": {"sectionListRenderer": {"contents": [
          {"itemSectionRenderer": {"contents": [
            {"channelRenderer": {
              "channelId": "UCrecipes",
              "title": {"simpleText": "Recipe Channel"},
              "thumbnail": {"thumbnails": [
                {"url": "//yt3.googleusercontent.com/small=s88"},
                {"url": "//yt3.googleusercontent.com/large=s176"}]},
              "subscriberCountText": {"simpleText": "@recipechannel"},
              "videoCountText": {"simpleText": "1.66M subscribers"}}},
            {"lockupViewModel": {
              "contentId": "PLitalian",
              "contentType": "LOCKUP_CONTENT_TYPE_PLAYLIST",
              "metadata": {"lockupMetadataViewModel": {"title": {"content": "Italian Food"}}},
              "contentImage": {"collectionThumbnailViewModel": {"primaryThumbnail": {"thumbnailViewModel": {
                "image": {"sources": [
                  {"url": "https://i.ytimg.com/vi/v1/small.jpg"},
                  {"url": "https://i.ytimg.com/vi/v1/large.jpg"}]},
                "overlays": [{"thumbnailOverlayBadgeViewModel": {"thumbnailBadges": [
                  {"thumbnailBadgeViewModel": {"text": "395 videos"}}]}}]}}}}}},
            {"lockupViewModel": {
              "contentId": "RDmix",
              "contentType": "LOCKUP_CONTENT_TYPE_PLAYLIST",
              "metadata": {"lockupMetadataViewModel": {"title": {"content": "Mix – Cooking"}}}}}
          ]}}
        ]}}}}}
        """

    private func parse(_ json: String) throws -> VideoGroup {
        let object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        return try InnerTubeAPI().parseSearchResults(from: object, title: "Search: q")
    }

    @Test("a channel result is parsed with its picture and subscriber count, not its handle")
    func channelParsed() throws {
        let group = try parse(response)
        #expect(
            group.channels == [
                Channel(
                    id: "UCrecipes", title: "Recipe Channel",
                    thumbnailURL: URL(string: "https://yt3.googleusercontent.com/large=s176"),
                    subscriberCount: "1.66M subscribers")
            ])
    }

    @Test("a playlist result is parsed with its picture and length; a Mix is left out")
    func playlistParsed() throws {
        let group = try parse(response)
        #expect(
            group.playlists == [
                PlaylistInfo(
                    id: "PLitalian", title: "Italian Food", videoCount: 395,
                    thumbnailURL: URL(string: "https://i.ytimg.com/vi/v1/large.jpg"))
            ])
        #expect(group.videos.isEmpty)
    }

    @Test("the view model shows a search's channels and playlists and drops them for the next one")
    func viewModelKeepsThem() async {
        let channel = Channel(id: "UCc", title: "C")
        let playlist = PlaylistInfo(id: "PLp", title: "P")
        let mock = MockInnerTubeAPI()
        var page = VideoGroup(title: "Page", nextPageToken: "p2")
        page.channels = [channel]
        page.playlists = [playlist]
        mock.searchResult = page
        let vm = SearchViewModel(api: mock, historyStore: SearchHistoryStore(suiteName: scratchSuiteName("test")))
        vm.query = "q"
        vm.applyFilter(SearchFilter(type: .channel))
        await waitForTasks { !vm.channels.isEmpty && !vm.isLoading }
        #expect(vm.channels == [channel])
        #expect(vm.playlists == [playlist])

        vm.loadMore()
        await waitForTasks { !vm.isLoading }
        #expect(vm.channels == [channel], "a later page repeating a channel adds it once")

        mock.searchResult = VideoGroup(title: "Other")
        vm.applyFilter(SearchFilter(type: .video))
        await waitForTasks { vm.channels.isEmpty && !vm.isLoading }
        #expect(vm.channels.isEmpty)
        #expect(vm.playlists.isEmpty)
    }
}
