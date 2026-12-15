import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Like counts")
struct VoteCountsTests {

    // MARK: Compact formatting

    @Test(
        arguments: [
            (0, "0"), (340, "340"), (999, "999"), (1_000, "1K"), (1_234, "1.2K"), (1_299, "1.2K"),
            (12_345, "12K"), (999_999, "999K"), (1_000_000, "1M"), (1_234_567, "1.2M"),
            (12_345_678, "12M"), (3_400_000_000, "3.4B"), (-5, "0"),
        ])
    func compactCount(count: Int, expected: String) {
        #expect(CompactCount.format(count) == expected)
    }

    // MARK: The user's own vote

    @Test func ownVoteAdjustsTheLikes() {
        let counts = VideoVoteCounts(likes: 10)
        #expect(counts.adjusted(from: .none, to: .like) == VideoVoteCounts(likes: 11))
        #expect(counts.adjusted(from: .like, to: .dislike) == VideoVoteCounts(likes: 9))
        #expect(counts.adjusted(from: .none, to: .dislike) == counts)
        #expect(counts.adjusted(from: .like, to: .like) == counts)
        #expect(VideoVoteCounts(likes: 0).adjusted(from: .like, to: .none) == VideoVoteCounts(likes: 0))
    }

    // MARK: Player

    @MainActor
    @Test func playerShowsTheUsersLikeAtOnce() {
        let vm = PlaybackViewModel()
        vm.likeDislike.setLikeStatus(.none)
        vm.likeDislike.beginCounts(youTubeLikes: 42)
        #expect(vm.voteCounts == VideoVoteCounts(likes: 42))
        vm.likeDislike.setLikeStatus(.like)
        #expect(vm.voteCounts?.likes == 43)
    }

    @MainActor
    @Test func unknownCountsShowNothing() {
        let vm = PlaybackViewModel()
        vm.likeDislike.beginCounts(youTubeLikes: nil)
        #expect(vm.voteCounts == nil)
    }

    // MARK: Failed votes

    @MainActor
    @Test func failedVoteRollsBack() async {
        let api = FakePlaybackAPI()
        await api.failVotes()
        let votes = LikeDislikeController(api: api, logError: { _ in })
        await votes.like(videoId: "A")?.value
        #expect(votes.likeStatus == .none)
    }

    @MainActor
    @Test func failedVoteLeavesTheNextVideoAlone() async {
        let api = FakePlaybackAPI()
        await api.failVotes()
        let votes = LikeDislikeController(api: api, logError: { _ in })
        let request = votes.like(videoId: "A")
        votes.setLikeStatus(.dislike)  // the next video's own state arrives
        await request?.value
        #expect(votes.likeStatus == .dislike)
    }
}
