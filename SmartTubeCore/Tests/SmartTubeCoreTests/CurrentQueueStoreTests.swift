import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - CurrentQueueStoreTests
//
// Uses an isolated UserDefaults suite per test to avoid cross-test pollution.

@Suite("Current Queue Store")
struct CurrentQueueStoreTests {

    // MARK: - Helpers

    private func makeStore() -> CurrentQueueStore {
        CurrentQueueStore(suiteName: scratchSuiteName("test"))
    }

    private func makeVideo(id: String) -> Video {
        Video(id: id, title: "Video \(id)", channelTitle: "Channel")
    }

    // MARK: - Storage size

    @Test("the saved queue keeps what the player needs and drops the rest")
    func savedQueueIsSlim() async {
        let suite = scratchSuiteName("test")
        var video = makeVideo(id: "slim1111111")
        video.description = String(repeating: "long description ", count: 50)
        video.viewCount = 12_345
        video.duration = 300
        await CurrentQueueStore(suiteName: suite).append(video)

        let reloaded = await CurrentQueueStore(suiteName: suite).videoAt(index: 0)
        #expect(reloaded?.id == "slim1111111")
        #expect(reloaded?.title == video.title)
        #expect(reloaded?.duration == 300)
        #expect(reloaded?.description == nil)
        #expect(reloaded?.viewCount == nil)
    }

    // MARK: - Append & tag

    @Test("Appended video receives queue playlistId")
    func appendTagsPlaylistId() async {
        let store = makeStore()
        await store.append(makeVideo(id: "aaa11111111"))
        let v = await store.videoAt(index: 0)
        #expect(v?.playlistId == CurrentQueueStore.playlistID)
    }

    @Test("Appended video receives correct playlistIndex")
    func appendTagsPlaylistIndex() async {
        let store = makeStore()
        await store.append(makeVideo(id: "aaa11111111"))
        let v = await store.videoAt(index: 0)
        #expect(v?.playlistIndex == 0)
    }

    @Test("Three appended videos receive sequential playlistIndex values")
    func appendThreeIndexed() async {
        let store = makeStore()
        for id in ["aaa11111111", "bbb22222222", "ccc33333333"] {
            await store.append(makeVideo(id: id))
        }
        for i in 0..<3 {
            #expect(await store.videoAt(index: i)?.playlistIndex == i)
        }
    }

    @Test("videos.count increases with each append")
    func appendIncreasesCount() async {
        let store = makeStore()
        await store.append(makeVideo(id: "aaa11111111"))
        await store.append(makeVideo(id: "bbb22222222"))
        let count = await store.videos.count
        #expect(count == 2)
    }

    // MARK: - insertNext

    @Test("insertNext inserts video after specified index")
    func insertNextAfterIndex() async {
        let store = makeStore()
        await store.append(makeVideo(id: "aaa11111111"))
        await store.append(makeVideo(id: "ccc33333333"))
        await store.insertNext(makeVideo(id: "bbb22222222"), afterIndex: 0)
        let count = await store.videos.count
        #expect(count == 3)
        #expect(await store.videos[1].id == "bbb22222222")
    }

    @Test("insertNext with afterIndex -1 inserts at position 0")
    func insertNextAtStart() async {
        let store = makeStore()
        await store.append(makeVideo(id: "bbb22222222"))
        await store.insertNext(makeVideo(id: "aaa11111111"), afterIndex: -1)
        #expect(await store.videos[0].id == "aaa11111111")
    }

    // MARK: - Play Next

    @Test("Play Next puts the video right after the one playing from the queue")
    func playNextAfterPlaying() async {
        let store = makeStore()
        for id in ["aaa11111111", "bbb22222222", "ccc33333333"] { await store.append(makeVideo(id: id)) }
        await store.setPlayingIndex(1)
        await store.insertAfterPlaying(makeVideo(id: "new11111111"))
        #expect(await store.videos.map(\.id) == ["aaa11111111", "bbb22222222", "new11111111", "ccc33333333"])
    }

    @Test("Play Next puts the video first when nothing from the queue is playing")
    func playNextWithoutPlaying() async {
        let store = makeStore()
        for id in ["aaa11111111", "bbb22222222"] { await store.append(makeVideo(id: id)) }
        await store.setPlayingIndex(1)
        await store.setPlayingIndex(nil)
        await store.insertAfterPlaying(makeVideo(id: "new11111111"))
        #expect(await store.videos.map(\.id) == ["new11111111", "aaa11111111", "bbb22222222"])
    }

    @Test("Play Next outside the queue makes the video the next one, once")
    func playNextOutsideQueueIsUpNext() async {
        let store = makeStore()
        await store.append(makeVideo(id: "aaa11111111"))
        await store.insertAfterPlaying(makeVideo(id: "new11111111"))
        #expect(await store.takeUpNext(excluding: "home1111111")?.id == "new11111111")
        #expect(await store.takeUpNext(excluding: "home1111111") == nil)
    }

    @Test("Several Play Next picks outside the queue play newest first")
    func playNextPicksNewestFirst() async {
        let store = makeStore()
        await store.insertAfterPlaying(makeVideo(id: "new11111111"))
        await store.insertAfterPlaying(makeVideo(id: "new22222222"))
        #expect(await store.takeUpNext(excluding: nil)?.id == "new22222222")
        #expect(await store.takeUpNext(excluding: nil)?.id == "new11111111")
    }

    @Test("Play Next on a video already in the queue still makes it the next one")
    func playNextOnQueuedVideoIsUpNext() async {
        let store = makeStore()
        for id in ["aaa11111111", "bbb22222222"] { await store.append(makeVideo(id: id)) }
        await store.insertAfterPlaying(makeVideo(id: "bbb22222222"))
        #expect(await store.takeUpNext(excluding: nil)?.id == "bbb22222222")
    }

    @Test("Play Next while the queue is playing leaves the queue order in charge")
    func playNextInsideQueueHasNoUpNext() async {
        let store = makeStore()
        for id in ["aaa11111111", "bbb22222222"] { await store.append(makeVideo(id: id)) }
        await store.setPlayingIndex(0)
        await store.insertAfterPlaying(makeVideo(id: "new11111111"))
        #expect(await store.takeUpNext(excluding: nil) == nil)
    }

    @Test("A pick is forgotten once it plays, and when the queue is replaced or cleared")
    func upNextForgotten() async {
        let store = makeStore()
        await store.insertAfterPlaying(makeVideo(id: "new11111111"))
        await store.setPlayingIndex(nil, videoId: "new11111111")
        #expect(await store.takeUpNext(excluding: nil) == nil)

        await store.insertAfterPlaying(makeVideo(id: "new22222222"))
        #expect(await store.takeUpNext(excluding: "new22222222") == nil)

        await store.insertAfterPlaying(makeVideo(id: "new33333333"))
        await store.replaceAll(with: [makeVideo(id: "ccc33333333")])
        #expect(await store.takeUpNext(excluding: nil) == nil)

        await store.insertAfterPlaying(makeVideo(id: "new44444444"))
        await store.clear()
        #expect(await store.takeUpNext(excluding: nil) == nil)
    }

    @Test("Replacing or clearing the queue forgets the playing position")
    func replaceForgetsPlaying() async {
        let store = makeStore()
        for id in ["aaa11111111", "bbb22222222"] { await store.append(makeVideo(id: id)) }
        await store.setPlayingIndex(1)
        await store.replaceAll(with: [makeVideo(id: "ccc33333333"), makeVideo(id: "ddd44444444")])
        await store.insertAfterPlaying(makeVideo(id: "new11111111"))
        #expect(await store.videos.first?.id == "new11111111")
    }

    // MARK: - clear

    @Test("clear() empties the queue")
    func clearEmptiesQueue() async {
        let store = makeStore()
        await store.append(makeVideo(id: "aaa11111111"))
        await store.clear()
        let count = await store.videos.count
        #expect(count == 0)
    }

    @Test("clear() on already-empty queue does not crash")
    func clearEmptyNoCrash() async {
        let store = makeStore()
        await store.clear()  // passes if no crash
    }

    // MARK: - videoAt

    @Test("videoAt(index:) returns nil for out-of-range index")
    func videoAtOutOfRange() async {
        let store = makeStore()
        let v = await store.videoAt(index: 99)
        #expect(v == nil)
    }

    @Test("videoAt(index:) returns nil on empty queue")
    func videoAtEmptyQueue() async {
        let store = makeStore()
        let v = await store.videoAt(index: 0)
        #expect(v == nil)
    }

    // MARK: - Persistence

    @Test("Persistence round-trip restores videos in order")
    func persistenceRoundTrip() async {
        let suiteName = scratchSuiteName("test")
        let storeA = CurrentQueueStore(suiteName: suiteName)
        await storeA.append(makeVideo(id: "aaa11111111"))
        await storeA.append(makeVideo(id: "bbb22222222"))

        let storeB = CurrentQueueStore(suiteName: suiteName)
        let count = await storeB.videos.count
        #expect(count == 2)
        #expect(await storeB.videos[0].id == "aaa11111111")
        #expect(await storeB.videos[1].id == "bbb22222222")
    }

    @Test("clear() removes persisted data so a new store starts empty")
    func clearRemovesPersistence() async {
        let suiteName = scratchSuiteName("test")
        let storeA = CurrentQueueStore(suiteName: suiteName)
        await storeA.append(makeVideo(id: "aaa11111111"))
        await storeA.clear()

        let storeB = CurrentQueueStore(suiteName: suiteName)
        let count = await storeB.videos.count
        #expect(count == 0)
    }

    // MARK: - Duplicate guard

    @Test("Appending the same video ID twice keeps count at 1")
    func appendDuplicateIgnored() async {
        let store = makeStore()
        await store.append(makeVideo(id: "aaa11111111"))
        await store.append(makeVideo(id: "aaa11111111"))
        let count = await store.videos.count
        #expect(count == 1)
    }

    @Test("insertNext with duplicate ID is a no-op")
    func insertNextDuplicateIgnored() async {
        let store = makeStore()
        await store.append(makeVideo(id: "aaa11111111"))
        await store.insertNext(makeVideo(id: "aaa11111111"), afterIndex: 0)
        let count = await store.videos.count
        #expect(count == 1)
    }

    // MARK: - Capacity

    @Test("Appending beyond maxCount is silently ignored")
    func maxCountEnforced() async {
        let store = makeStore()
        for i in 0..<501 {
            await store.append(makeVideo(id: String(format: "v%011d", i)))
        }
        let count = await store.videos.count
        #expect(count == 500)
    }

    // MARK: - replaceAll

    @Test("replaceAll replaces existing videos with new set")
    func replaceAllReplacesAllVideos() async {
        let store = makeStore()
        await store.append(makeVideo(id: "aaa11111111"))
        await store.append(makeVideo(id: "bbb22222222"))
        await store.append(makeVideo(id: "ccc33333333"))
        let newVideos = [makeVideo(id: "ddd44444444"), makeVideo(id: "eee55555555")]
        await store.replaceAll(with: newVideos)
        let count = await store.videos.count
        #expect(count == 2)
        #expect(await store.videos[0].id == "ddd44444444")
        #expect(await store.videos[1].id == "eee55555555")
    }

    @Test("replaceAll assigns correct playlistIndex via videoAt")
    func replaceAllAssignsCorrectPlaylistIndexViaVideoAt() async {
        let store = makeStore()
        let v0 = makeVideo(id: "aaa11111111")
        let v1 = makeVideo(id: "bbb22222222")
        let v2 = makeVideo(id: "ccc33333333")
        await store.replaceAll(with: [v0, v1, v2])
        let queued = await store.videoAt(index: 1)
        #expect(queued?.playlistIndex == 1)
        #expect(queued?.playlistId == CurrentQueueStore.playlistID)
    }

    @Test("replaceAll respects maxCount")
    func replaceAllRespectsMaxCount() async {
        let store = makeStore()
        let videos = (0..<501).map { makeVideo(id: String(format: "v%011d", $0)) }
        await store.replaceAll(with: videos)
        let count = await store.videos.count
        #expect(count == 500)
    }

    @Test("Playing an item past maxCount from a long list keeps the part around it")
    func replaceAllAroundLateIndex() async {
        let store = makeStore()
        let videos = (0..<5_000).map { makeVideo(id: String(format: "v%011d", $0)) }
        let position = await store.replaceAll(with: videos, around: 600)
        #expect(await store.videos.count == 500)
        #expect(await store.videoAt(index: position)?.id == videos[600].id)
        #expect(await store.replaceAll(with: videos, around: 4_990) == 490)
        #expect(await store.replaceAll(with: Array(videos.prefix(3)), around: 2) == 2)
    }

    @Test("replaceAll allows duplicate video IDs")
    func replaceAllAllowsDuplicateVideoIds() async {
        let store = makeStore()
        let v = makeVideo(id: "aaa11111111")
        await store.replaceAll(with: [v, v])
        let count = await store.videos.count
        #expect(count == 2)
    }

    @Test("queue populated from search results: videoAt returns queue-tagged video and next advances in order")
    func queueFromSearchResultsAdvancesInOrder() async {
        let store = makeStore()
        let videos = [
            makeVideo(id: "aaa11111111"),
            makeVideo(id: "bbb22222222"),
            makeVideo(id: "ccc33333333"),
        ]
        await store.replaceAll(with: videos)
        let startIdx = videos.firstIndex(where: { $0.id == "bbb22222222" }) ?? 0
        let toPlay = await store.videoAt(index: startIdx)
        #expect(toPlay?.id == "bbb22222222")
        #expect(toPlay?.playlistId == CurrentQueueStore.playlistID)
        #expect(toPlay?.playlistIndex == 1)
        let next = await store.videoAt(index: (toPlay?.playlistIndex ?? 0) + 1)
        #expect(next?.id == "ccc33333333")
        #expect(next?.playlistIndex == 2)
    }

    @Test("queue populated from search results: videoAt tags video with queue playlistId not raw search playlistId")
    func queueFromSearchResultsUsesQueuePlaylistId() async {
        let store = makeStore()
        var v = makeVideo(id: "aaa11111111")
        v.playlistId = "some_raw_playlist_id"  // as if fetched from YouTube search
        await store.replaceAll(with: [v])
        let queued = await store.videoAt(index: 0)
        #expect(queued?.playlistId == CurrentQueueStore.playlistID)
    }

    // MARK: - remainingVideos(after:)

    @Test("remainingVideos: empty queue returns empty array")
    func remainingVideosEmptyQueue() async {
        let store = makeStore()
        let result = await store.remainingVideos(after: 0)
        #expect(result.isEmpty)
    }

    @Test("remainingVideos: after last index returns empty array")
    func remainingVideosAfterLastIndex() async {
        let store = makeStore()
        for id in ["aaa11111111", "bbb22222222", "ccc33333333"] {
            await store.append(makeVideo(id: id))
        }
        let result = await store.remainingVideos(after: 2)
        #expect(result.isEmpty)
    }

    @Test("remainingVideos: after out-of-bounds index returns empty array")
    func remainingVideosOutOfBounds() async {
        let store = makeStore()
        await store.append(makeVideo(id: "aaa11111111"))
        let result = await store.remainingVideos(after: 99)
        #expect(result.isEmpty)
    }

    @Test("remainingVideos: returns correct slice from middle of queue")
    func remainingVideosMiddleSlice() async {
        let store = makeStore()
        for id in ["aaa11111111", "bbb22222222", "ccc33333333", "ddd44444444"] {
            await store.append(makeVideo(id: id))
        }
        let result = await store.remainingVideos(after: 1)
        #expect(result.count == 2)
        #expect(result[0].id == "ccc33333333")
        #expect(result[1].id == "ddd44444444")
    }

    @Test("remainingVideos: all returned videos have queue playlistId")
    func remainingVideosTaggedWithPlaylistId() async {
        let store = makeStore()
        for id in ["aaa11111111", "bbb22222222", "ccc33333333"] {
            await store.append(makeVideo(id: id))
        }
        let result = await store.remainingVideos(after: 0)
        #expect(result.allSatisfy { $0.playlistId == CurrentQueueStore.playlistID })
    }

    @Test("remainingVideos: returned videos carry correct sequential playlistIndex values")
    func remainingVideosPlaylistIndexTags() async {
        let store = makeStore()
        for id in ["aaa11111111", "bbb22222222", "ccc33333333", "ddd44444444"] {
            await store.append(makeVideo(id: id))
        }
        let result = await store.remainingVideos(after: 1)
        // after index 1, videos are at original positions 2 and 3
        #expect(result[0].playlistIndex == 2)
        #expect(result[1].playlistIndex == 3)
    }

    @Test("remainingVideos: single-video queue returns empty (no video after last)")
    func remainingVideosSingleVideoQueue() async {
        let store = makeStore()
        await store.append(makeVideo(id: "aaa11111111"))
        let result = await store.remainingVideos(after: 0)
        #expect(result.isEmpty)
    }

    // MARK: - entry(for:)

    @Test("entry(for:): a video listed on the queue's page plays at its place, wherever it moved")
    func entryForListedVideo() async {
        let store = makeStore()
        // The same video twice: the index tells the entries apart.
        await store.replaceAll(with: ["aaa11111111", "bbb22222222", "aaa11111111"].map { makeVideo(id: $0) })
        var listed = makeVideo(id: "aaa11111111")
        listed.playlistIndex = 2
        #expect(await store.entry(for: listed).playlistIndex == 2)

        await store.replaceAll(with: ["ccc33333333", "aaa11111111"].map { makeVideo(id: $0) })
        let moved = await store.entry(for: listed)
        #expect(moved.playlistIndex == 1)
        #expect(moved.playlistId == CurrentQueueStore.playlistID)
        #expect(await store.videos.count == 2)
    }

    @Test("entry(for:): a video no longer in the queue plays on its own")
    func entryForRemovedVideo() async {
        let store = makeStore()
        var listed = makeVideo(id: "aaa11111111")
        listed.playlistId = CurrentQueueStore.playlistID
        listed.playlistIndex = 0
        let single = await store.entry(for: listed)
        #expect(single.id == "aaa11111111")
        #expect(single.playlistId == nil)
        #expect(single.playlistIndex == nil)
    }
}
