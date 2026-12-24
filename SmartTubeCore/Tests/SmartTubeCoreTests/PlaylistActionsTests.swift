import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - PlaylistActionsTests
//
// What the menus' Watch Later and playlist actions send, remember and tell the viewer.

@Suite("PlaylistActions")
@MainActor
struct PlaylistActionsTests {

    private let mock = MockInnerTubeAPI()
    private let store = WatchLaterMembershipStore(defaults: scratchDefaults("actions"))
    private var actions: PlaylistActions { PlaylistActions(api: mock, watchLater: store) }

    private func video(entryToken: String? = nil) -> Video {
        var video = Video(id: "v1", title: "One", channelTitle: "c")
        video.setVideoId = entryToken
        return video
    }

    private var requests: [[String]] { mock.calls.map { [$0.method] + $0.args } }

    @Test("saving and removing say so and keep the saved mark in step")
    func saveAndRemove() async {
        let saved = await actions.saveToWatchLater(video())
        #expect(saved.title == "Saved to Watch Later")
        #expect(saved.message == "\"One\" was added to your Watch Later playlist.")
        #expect(saved.notice == "Saved to Watch Later")
        #expect(store.contains("v1"))

        let removed = await actions.removeFromWatchLater(video(), entryToken: "entry")
        #expect(removed.title == "Removed from Watch Later")
        #expect(!store.contains("v1"))
    }

    @Test("a refused request says why, and the saved mark stays as it was")
    func failures() async {
        mock.errorToThrow = APIError.unavailable("No network")

        let save = await actions.saveToWatchLater(video())
        #expect(save.title == "Could Not Save")
        #expect(save.message == "No network")
        #expect(save.notice == "Could Not Save: No network")
        #expect(!store.contains("v1"))

        let playlist = PlaylistInfo(id: "PL1", title: "Mix")
        #expect(
            await actions.add(video(), to: playlist, mode: .copy, source: nil).title == "Could Not Update Playlist")
        #expect(
            await actions.add(video(), to: playlist, mode: .save, source: nil).title == "Could Not Add to Playlist")
    }

    @Test("without its entry token a video can't be removed, or moved, which would only copy it")
    func missingEntryToken() async {
        let removed = await actions.removeFromWatchLater(video(), entryToken: nil)
        #expect(removed.title == "Could Not Remove")
        #expect(removed.message == "Missing playlist entry information for \"One\".")

        let moved = await actions.add(
            video(), to: PlaylistInfo(id: "PL2", title: "Two"), mode: .move, source: "PL1")
        #expect(moved.title == "Could Not Update Playlist")
        #expect(requests.isEmpty)
    }

    @Test("a copy leaves the video where it is; a move takes it out after adding it")
    func copyAndMove() async {
        let target = PlaylistInfo(id: "PL2", title: "Two")

        let copied = await actions.add(video(entryToken: "entry"), to: target, mode: .copy, source: "PL1")
        #expect(requests == [["addToPlaylist", "PL2", "v1"]])
        #expect(copied.message == "\"One\" was added to \"Two\".")
        #expect(copied.notice == "Added to Playlist: Two")

        mock.calls = []
        _ = await actions.add(video(entryToken: "entry"), to: target, mode: .move, source: "PL1")
        #expect(requests == [["addToPlaylist", "PL2", "v1"], ["removeFromPlaylist", "PL1", "entry"]])
    }

    @Test("a moved video leaves the open playlist it came from, its other entry there stays")
    func moveUpdatesTheOpenPlaylist() async {
        var repeated = video(entryToken: "entry-2")
        repeated.title = "Again"
        mock.playlistVideosResult = VideoGroup(title: "", videos: [video(entryToken: "entry-1"), repeated])
        let open = PlaylistViewModel(api: mock)
        open.load(playlistId: "PL1")
        let other = PlaylistViewModel(api: mock)
        other.load(playlistId: "PL3")
        await waitForTasks { open.videos.count == 2 && other.videos.count == 2 }

        _ = await actions.add(
            video(entryToken: "entry-1"), to: PlaylistInfo(id: "PL2", title: "Two"), mode: .move, source: "PL1")
        await waitForTasks { open.videos.count == 1 }

        #expect(open.videos.map(\.title) == ["Again"])
        #expect(other.videos.count == 2)
    }

    @Test("Watch Later as the picked or the left playlist changes the saved mark")
    func watchLaterInPicker() async {
        let watchLater = PlaylistInfo(id: "WL", title: "Watch Later")
        mock.addToWatchLaterResult = "new-entry"
        _ = await actions.add(video(), to: watchLater, mode: .copy, source: nil)
        #expect(store.contains("v1"))
        #expect(store.entryToken(for: video(), listedInWatchLater: false) == "new-entry")

        _ = await actions.add(
            video(entryToken: "entry"), to: PlaylistInfo(id: "PL2", title: "Two"), mode: .move, source: "WL")
        #expect(!store.contains("v1"))
    }
}
