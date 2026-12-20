import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - PlaylistViewModelQueueLoaderTests
//
// Verifies the QueuedPlaylistLoader seam.
// Uses a mock loader so PlaylistViewModel's queue path can be exercised
// without depending on CurrentQueueStore or any network calls.

// MARK: - Mock helpers

private struct MockQueueLoader: QueuedPlaylistLoader {
    let stubbedVideos: [Video]?
    let expectedPlaylistId: String

    func loadQueuedVideos(for playlistId: String) async -> [Video]? {
        guard playlistId == expectedPlaylistId else { return nil }
        return stubbedVideos
    }
}

private func makeVideo(id: String) -> Video {
    Video(id: id, title: "Video \(id)", channelTitle: "Channel")
}

// MARK: - Tests

@Suite("PlaylistViewModel QueuedPlaylistLoader seam")
@MainActor
struct PlaylistViewModelQueueLoaderTests {

    @Test("Uses queue loader videos when loader returns non-nil")
    func usesQueueLoaderVideos() async throws {
        let queueVideos = [makeVideo(id: "aaa"), makeVideo(id: "bbb")]
        let loader = MockQueueLoader(
            stubbedVideos: queueVideos,
            expectedPlaylistId: "QUEUE_PLAYLIST"
        )
        let vm = PlaylistViewModel(
            api: MockInnerTubeAPI(),
            queueLoader: loader
        )

        vm.load(playlistId: "QUEUE_PLAYLIST")

        await waitForTasks(until: { !vm.videos.isEmpty })

        #expect(vm.videos.count == 2)
        #expect(vm.videos.first?.id == "aaa")
    }

    @Test("Back on the queue's page it is read again, and the old list shows until then")
    func queueIsReadAgain() async {
        let loader = MockQueueLoader(stubbedVideos: [makeVideo(id: "aaa")], expectedPlaylistId: "QUEUE_PLAYLIST")
        let vm = PlaylistViewModel(api: MockInnerTubeAPI(), queueLoader: loader)
        vm.load(playlistId: "QUEUE_PLAYLIST")
        await vm.fetchTask?.value

        vm.load(playlistId: "QUEUE_PLAYLIST")
        #expect(vm.isLoading)
        #expect(vm.videos.map(\.id) == ["aaa"])
        await vm.fetchTask?.value

        #expect(vm.videos.map(\.id) == ["aaa"])
        #expect(!vm.isLoading)
    }

    @Test("Loader returning nil falls through to API path")
    func loaderReturningNilFallsThrough() async {
        let loader = MockQueueLoader(
            stubbedVideos: nil,
            expectedPlaylistId: "QUEUE_PLAYLIST"
        )
        let api = MockInnerTubeAPI()
        api.playlistVideosResult = VideoGroup(title: "PL", videos: [makeVideo(id: "ccc")])
        let vm = PlaylistViewModel(api: api, queueLoader: loader)
        // A non-queue playlist ID — loader returns nil, so API path is taken.
        vm.load(playlistId: "PLsomeOtherPlaylist")
        await vm.fetchTask?.value

        #expect(api.calls.contains { $0.method == "fetchPlaylistVideos" })
        #expect(vm.videos.map(\.id) == ["ccc"])
    }

    @Test("CurrentQueuePlaylistLoader returns nil for non-queue playlist ID")
    func currentQueueLoaderRejectsNonQueueId() async {
        let loader = CurrentQueuePlaylistLoader()
        let result = await loader.loadQueuedVideos(for: "PLsomeRandomPlaylist")
        #expect(result == nil)
    }
}
