import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - FeedHideNotificationTests
//
// Verifies that SearchViewModel, ChannelViewModel, and PlaylistViewModel
// all remove the relevant videos when .hideVideoFromFeed and
// .hideChannelFromFeed notifications fire (task #216).

private func makeVideo(id: String, channelId: String = "ch_default") -> Video {
    Video(id: id, title: "Video \(id)", channelTitle: "Channel", channelId: channelId)
}

private func postHideVideo(id: String) {
    NotificationCenter.default.post(
        name: .hideVideoFromFeed,
        object: nil,
        userInfo: ["videoId": id]
    )
}

private func postHideChannel(id: String) {
    NotificationCenter.default.post(
        name: .hideChannelFromFeed,
        object: nil,
        userInfo: ["channelId": id]
    )
}

/// Posts `.hideVideoFromFeed` until `condition` holds. The ViewModel's observer subscribes
/// when its task starts, so a single early post could go unseen.
@MainActor
private func postHideVideoAndWait(id: String, until condition: @MainActor () -> Bool) async {
    await waitForTasks(until: {
        if condition() { return true }
        postHideVideo(id: id)
        return false
    })
}

/// Posts `.hideChannelFromFeed` until `condition` holds. See `postHideVideoAndWait`.
@MainActor
private func postHideChannelAndWait(id: String, until condition: @MainActor () -> Bool) async {
    await waitForTasks(until: {
        if condition() { return true }
        postHideChannel(id: id)
        return false
    })
}

// MARK: - SearchViewModel

@Suite("SearchViewModel feed hide notifications")
@MainActor
struct SearchViewModelFeedHideTests {

    private func makeVM(videos: [Video]) -> SearchViewModel {
        let mock = MockInnerTubeAPI()
        mock.searchResult = VideoGroup(title: "Results", videos: videos)
        return SearchViewModel(
            api: mock,
            historyStore: SearchHistoryStore(suiteName: "test-\(UUID().uuidString)")
        )
    }

    private func loadedVM(videos: [Video]) async -> SearchViewModel {
        let vm = makeVM(videos: videos)
        vm.query = "test query"
        vm.search()
        await vm.searchTask?.value
        return vm
    }

    @Test("hideVideoFromFeed removes matching video from search results")
    func hideVideoRemovesFromResults() async throws {
        let id1 = "search-hide-video-keep-\(UUID().uuidString)"
        let id2 = "search-hide-video-remove-\(UUID().uuidString)"
        let vm = await loadedVM(videos: [
            makeVideo(id: id2),
            makeVideo(id: id1),
        ])
        #expect(vm.results.count == 2)

        await postHideVideoAndWait(id: id2, until: { vm.results.count == 1 })

        #expect(vm.results.count == 1)
        #expect(vm.results.first?.id == id1)
    }

    @Test("hideVideoFromFeed with unknown id does not change results")
    func hideVideoUnknownIdNoChange() async throws {
        let id = "search-no-change-\(UUID().uuidString)"
        let first = "search-marker1-\(UUID().uuidString)"
        let second = "search-marker2-\(UUID().uuidString)"
        let vm = await loadedVM(videos: [makeVideo(id: id), makeVideo(id: first), makeVideo(id: second)])

        // Once `first` is hidden the observer is listening; notifications reach it in order,
        // so once `second` is hidden the unknown one was handled too.
        await postHideVideoAndWait(id: first, until: { !vm.results.contains { $0.id == first } })
        postHideVideo(id: "search-unknown-\(UUID().uuidString)")
        await postHideVideoAndWait(id: second, until: { !vm.results.contains { $0.id == second } })

        #expect(vm.results.map(\.id) == [id])
    }

    @Test("hideChannelFromFeed removes all videos from that channel")
    func hideChannelRemovesAllFromChannel() async throws {
        let channel1 = "search-ch-remove-\(UUID().uuidString)"
        let channel2 = "search-ch-keep-\(UUID().uuidString)"
        let vm = await loadedVM(videos: [
            makeVideo(id: "va-\(UUID().uuidString)", channelId: channel1),
            makeVideo(id: "vb-\(UUID().uuidString)", channelId: channel1),
            makeVideo(id: "vc-\(UUID().uuidString)", channelId: channel2),
        ])
        #expect(vm.results.count == 3)

        await postHideChannelAndWait(id: channel1, until: { vm.results.count == 1 })

        #expect(vm.results.count == 1)
        #expect(vm.results.first?.channelId == channel2)
    }

    @Test("hideChannelFromFeed with unknown channelId does not change results")
    func hideChannelUnknownIdNoChange() async throws {
        let channel = "search-ch-safe-\(UUID().uuidString)"
        let first = "search-ch-marker1-\(UUID().uuidString)"
        let second = "search-ch-marker2-\(UUID().uuidString)"
        let vm = await loadedVM(videos: [
            makeVideo(id: "vd-\(UUID().uuidString)", channelId: channel),
            makeVideo(id: "ve-\(UUID().uuidString)", channelId: first),
            makeVideo(id: "vf-\(UUID().uuidString)", channelId: second),
        ])

        // Once `first` is hidden the observer is listening; notifications reach it in order,
        // so once `second` is hidden the unknown one was handled too.
        await postHideChannelAndWait(id: first, until: { !vm.results.contains { $0.channelId == first } })
        postHideChannel(id: "search-unknown-ch-\(UUID().uuidString)")
        await postHideChannelAndWait(id: second, until: { !vm.results.contains { $0.channelId == second } })

        #expect(vm.results.map(\.channelId) == [channel])
    }
}

// MARK: - ChannelViewModel

@Suite("ChannelViewModel feed hide notifications")
@MainActor
struct ChannelViewModelFeedHideTests {

    private func loadedVM(videos: [Video]) async -> ChannelViewModel {
        let mock = MockInnerTubeAPI()
        mock.channelResult = (
            Channel(id: "ch_root", title: "Root Channel"),
            VideoGroup(title: "Videos", videos: videos)
        )
        let vm = ChannelViewModel(api: mock)
        vm.load(channelId: "ch_root")
        await waitForTasks(until: { vm.videos.count == videos.count })
        return vm
    }

    @Test("hideVideoFromFeed removes matching video from channel videos")
    func hideVideoRemovesFromChannelVideos() async throws {
        let id1 = "ch-keep-\(UUID().uuidString)"
        let id2 = "ch-remove-\(UUID().uuidString)"
        let vm = await loadedVM(videos: [
            makeVideo(id: id2),
            makeVideo(id: id1),
        ])
        #expect(vm.videos.count == 2)

        await postHideVideoAndWait(id: id2, until: { vm.videos.count == 1 })

        #expect(vm.videos.count == 1)
        #expect(vm.videos.first?.id == id1)
    }

    @Test("hideChannelFromFeed removes all videos matching channelId")
    func hideChannelRemovesAllFromChannelVideos() async throws {
        let ch1 = "chvm-remove-\(UUID().uuidString)"
        let ch2 = "chvm-keep-\(UUID().uuidString)"
        let vm = await loadedVM(videos: [
            makeVideo(id: "va-\(UUID().uuidString)", channelId: ch1),
            makeVideo(id: "vb-\(UUID().uuidString)", channelId: ch2),
        ])
        #expect(vm.videos.count == 2)

        await postHideChannelAndWait(id: ch1, until: { vm.videos.count == 1 })

        #expect(vm.videos.count == 1)
        #expect(vm.videos.first?.channelId == ch2)
    }
}

// MARK: - PlaylistViewModel

private struct EmptyQueueLoader: QueuedPlaylistLoader {
    func loadQueuedVideos(for playlistId: String) async -> [Video]? { nil }
}

@Suite("PlaylistViewModel feed hide notifications")
@MainActor
struct PlaylistViewModelFeedHideTests {

    private func loadedVM(videos: [Video]) async -> PlaylistViewModel {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = VideoGroup(title: "Playlist", videos: videos)
        let vm = PlaylistViewModel(api: mock, queueLoader: EmptyQueueLoader())
        vm.load(playlistId: "pl_test_123")
        await waitForTasks(until: { vm.videos.count == videos.count })
        return vm
    }

    @Test("hideVideoFromFeed removes matching video from playlist videos")
    func hideVideoRemovesFromPlaylist() async throws {
        let id1 = "pl-keep-\(UUID().uuidString)"
        let id2 = "pl-remove-\(UUID().uuidString)"
        let vm = await loadedVM(videos: [
            makeVideo(id: id2),
            makeVideo(id: id1),
        ])
        #expect(vm.videos.count == 2)

        await postHideVideoAndWait(id: id2, until: { vm.videos.count == 1 })

        #expect(vm.videos.count == 1)
        #expect(vm.videos.first?.id == id1)
    }

    @Test("hideChannelFromFeed removes all videos from that channel in playlist")
    func hideChannelRemovesFromPlaylist() async throws {
        let ch1 = "plch-remove-\(UUID().uuidString)"
        let ch2 = "plch-keep-\(UUID().uuidString)"
        let vm = await loadedVM(videos: [
            makeVideo(id: "va-\(UUID().uuidString)", channelId: ch1),
            makeVideo(id: "vb-\(UUID().uuidString)", channelId: ch1),
            makeVideo(id: "vc-\(UUID().uuidString)", channelId: ch2),
        ])
        #expect(vm.videos.count == 3)

        await postHideChannelAndWait(id: ch1, until: { vm.videos.count == 1 })

        #expect(vm.videos.count == 1)
        #expect(vm.videos.first?.channelId == ch2)
    }
}

// MARK: - AppSettings blockedChannels persistence

@Suite("AppSettings blockedChannels")
struct AppSettingsBlockedChannelsTests {

    @Test("blockedChannels defaults to empty")
    func defaultsToEmpty() {
        let settings = AppSettings()
        #expect(settings.blockedChannels.isEmpty)
    }

    @Test("blockedChannels encodes and decodes correctly")
    func encodeDecode() throws {
        var settings = AppSettings()
        settings.blockedChannels = ["ch_1": "Cool Channel", "ch_2": "Another Channel"]

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)

        #expect(decoded.blockedChannels["ch_1"] == "Cool Channel")
        #expect(decoded.blockedChannels["ch_2"] == "Another Channel")
        #expect(decoded.blockedChannels.count == 2)
    }

    @Test("blockedChannels missing from JSON decodes to empty (migration safe)")
    func missingKeyDecodesToEmpty() throws {
        let json = Data("{}".utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(decoded.blockedChannels.isEmpty)
    }
}
