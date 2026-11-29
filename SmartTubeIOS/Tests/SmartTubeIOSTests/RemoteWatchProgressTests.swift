import Foundation
import Testing

@testable import SmartTubeIOSCore

/// A video finished on another device must show as finished, even when an older local
/// position exists.
@Suite("Remote watch progress vs local position")
struct RemoteWatchProgressTests {

    private func video(_ remote: Double?) -> Video {
        Video(id: "vid1", title: "Test", channelTitle: "Channel", watchProgress: remote)
    }

    @Test func remoteFinishedWinsOverOlderLocalPosition() {
        #expect(video(1.0).resolvedWatchProgress(local: 0.3) == 1.0)
        #expect(video(0.96).resolvedWatchProgress(local: 0.3) == 0.96)
    }

    @Test func localWinsWhileRemoteIsPartial() {
        #expect(video(0.2).resolvedWatchProgress(local: 0.6) == 0.6)
    }

    @Test func remoteUsedWhenNoLocalPosition() {
        #expect(video(0.4).resolvedWatchProgress(local: nil) == 0.4)
        #expect(video(nil).resolvedWatchProgress(local: nil) == nil)
    }

    @Test func finishedRemotelyThreshold() {
        #expect(video(0.95).isFinishedRemotely)
        #expect(!video(0.94).isFinishedRemotely)
        #expect(!video(nil).isFinishedRemotely)
    }
}
