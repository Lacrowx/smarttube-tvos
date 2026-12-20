import Foundation
import MediaPlayer
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

/// Regression: Now Playing lacked next/previous buttons because the commands were never registered in
/// setupRemoteCommandCenter().
@Suite(.serialized)  // MPRemoteCommandCenter.shared() is process-wide
@MainActor
struct NowPlayingCommandsTests {

    // MARK: - isEnabled reflects hasNext / hasPrevious

    @Test func nextTrackCommandEnabledWhenHasNext() {
        let vm = PlaybackViewModel()
        vm.setupRemoteCommandCenter()

        // Provide a minimal video so updateNowPlayingInfo() doesn't bail early.
        let video = Video(id: "testVideo", title: "Test", channelTitle: "Chan")
        vm.currentVideo = video
        vm.hasNext = true
        vm.hasPrevious = false

        vm.updateNowPlayingInfo()

        #expect(MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled == true)
        #expect(MPRemoteCommandCenter.shared().previousTrackCommand.isEnabled == false)
    }

    @Test func previousTrackCommandEnabledWhenHasPrevious() {
        let vm = PlaybackViewModel()
        vm.setupRemoteCommandCenter()

        let video = Video(id: "testVideo2", title: "Test 2", channelTitle: "Chan")
        vm.currentVideo = video
        vm.hasNext = false
        vm.hasPrevious = true

        vm.updateNowPlayingInfo()

        #expect(MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled == false)
        #expect(MPRemoteCommandCenter.shared().previousTrackCommand.isEnabled == true)
    }

    // MARK: - Artwork fetch starts on new video

    @Test func artworkFetchStartedForNewVideo() {
        let vm = PlaybackViewModel()
        vm.setupRemoteCommandCenter()

        let thumbURL = URL(string: "https://i.ytimg.com/vi/testArtwork/hqdefault.jpg")!
        let video = Video(id: "artworkVideo", title: "Art", channelTitle: "Chan", thumbnailURL: thumbURL)
        vm.currentVideo = video
        vm.updateNowPlayingInfo()

        #expect(vm.cachedArtworkVideoID == "artworkVideo")
    }

    @Test func artworkFetchNotRestartedForSameVideo() {
        let vm = PlaybackViewModel()
        vm.setupRemoteCommandCenter()

        let thumbURL = URL(string: "https://i.ytimg.com/vi/sameVideo/hqdefault.jpg")!
        let video = Video(id: "sameVideo", title: "Same", channelTitle: "Chan", thumbnailURL: thumbURL)
        vm.currentVideo = video

        vm.updateNowPlayingInfo()
        // Simulate the fetch completing and setting cachedArtwork.
        vm.cachedArtwork = UIImage()

        vm.updateNowPlayingInfo()
        #expect(vm.cachedArtwork != nil)
        #expect(vm.cachedArtworkVideoID == "sameVideo")
    }

    @Test("The next video doesn't show the last one's picture")
    func artworkOfTheLastVideo() throws {
        let vm = PlaybackViewModel()
        vm.cachedArtworkVideoID = "last"
        vm.cachedArtwork = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { _ in }
        vm.currentVideo = Video(
            id: "next", title: "Next", channelTitle: "Chan", thumbnailURL: URL(string: "file:///missing.jpg"))

        vm.updateNowPlayingInfo()

        let artwork = try #require(vm.nowPlayingInfoCache[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)
        #expect((artwork.image(at: CGSize(width: 2, height: 2))?.size ?? .zero) == .zero)
    }
}
