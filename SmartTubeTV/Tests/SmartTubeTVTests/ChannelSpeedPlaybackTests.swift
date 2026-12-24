import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

/// `PlaybackViewModel`'s side of Remember Speed per Channel: one effective speed for every rate
/// restore, and a speed-menu pick remembered for the channel (never a pause or the app's own rate).
@MainActor
@Suite("Remember speed per channel — player")
struct ChannelSpeedPlaybackTests {

    /// The tvOS player with `video` loaded; the first rate change syncs `defaultRate`.
    private func makePlayer(
        video: Video = Video(id: "v1", title: "T", channelTitle: "C", channelId: "UCpodcast"),
        remember: Bool = true
    ) -> PlaybackViewModel {
        let vm = PlaybackViewModel()
        vm.settings.playbackSpeed = 1.0
        vm.settings.rememberSpeedPerChannel = remember
        vm.currentVideo = video
        vm.transportIsSystemOwned = true
        vm.rememberSpeedPickIfNeeded(rate: 1.0)
        return vm
    }

    @Test func effectiveSpeedIsTheChannelsSpeed() {
        let vm = PlaybackViewModel()
        vm.settings.playbackSpeed = 1.25
        vm.settings.channelPlaybackSpeeds = ["UCpodcast": 1.5]
        vm.currentVideo = Video(id: "v1", title: "T", channelTitle: "C", channelId: "UCpodcast")
        #expect(vm.effectivePlaybackSpeed == 1.5)
        vm.currentVideo = Video(id: "v2", title: "T", channelTitle: "C", channelId: "UCmusic")
        #expect(vm.effectivePlaybackSpeed == 1.25)
        vm.settings.rememberSpeedPerChannel = false
        vm.currentVideo = Video(id: "v1", title: "T", channelTitle: "C", channelId: "UCpodcast")
        #expect(vm.effectivePlaybackSpeed == 1.25)
    }

    @Test func loadSetsTheDefaultRateToTheChannelsSpeed() {
        let vm = PlaybackViewModel()
        vm.settings.channelPlaybackSpeeds = ["UCpodcast": 1.5]
        vm.currentVideo = Video(id: "v1", title: "T", channelTitle: "C", channelId: "UCpodcast")
        vm.syncDefaultRateWithEffectiveSpeed()
        #expect(vm.player.defaultRate == 1.5)
    }

    @Test func speedMenuPickIsRememberedForTheChannel() {
        let vm = makePlayer()
        var saved: [String: Double]?
        var savedNames: [String: String]?
        vm.saveChannelPlaybackSpeeds = { (saved, savedNames) = ($0, $1) }
        vm.player.defaultRate = 1.5  // what AVKit's speed menu sets
        vm.rememberSpeedPickIfNeeded(rate: 1.5)
        #expect(vm.settings.channelPlaybackSpeeds == ["UCpodcast": 1.5])
        #expect(saved == ["UCpodcast": 1.5])
        #expect(savedNames == ["UCpodcast": "C"])
        #expect(vm.settings.playbackSpeed == 1.0)
        #expect(vm.effectivePlaybackSpeed == 1.5)
    }

    @Test func missingChannelNamesAreFetched() async throws {
        let store = SettingsStore(defaults: try #require(UserDefaults(suiteName: "ChannelSpeedPlaybackTests")))
        store.settings = AppSettings()
        store.settings.channelPlaybackSpeeds = ["UCknown": 1.5, "UCnew": 2, "UCgone": 2]
        store.settings.channelPlaybackSpeedNames = ["UCknown": "Known"]
        let api = FakePlaybackAPI()
        await api.answerChannel(with: Channel(id: "UCknown", title: "Renamed"))
        await api.answerChannel(with: Channel(id: "UCnew", title: "New"))
        await store.fetchMissingSpeedChannelNames(from: api)
        #expect(store.settings.channelPlaybackSpeedNames == ["UCknown": "Known", "UCnew": "New"])
        #expect(store.settings.channelsWithSpeed["UCgone"]?.isEmpty == true)
    }

    @Test func pickingTheDefaultForgetsTheChannel() {
        let vm = makePlayer()
        vm.player.defaultRate = 1.5
        vm.rememberSpeedPickIfNeeded(rate: 1.5)
        vm.player.defaultRate = 1.0
        vm.rememberSpeedPickIfNeeded(rate: 1.0)
        #expect(vm.settings.channelPlaybackSpeeds.isEmpty)
        #expect(vm.settings.channelPlaybackSpeedNames.isEmpty)
    }

    @Test func pauseAndAppRateChangesAreNotRemembered() {
        let vm = makePlayer()
        var saveCount = 0
        vm.saveChannelPlaybackSpeeds = { _, _ in saveCount += 1 }
        vm.rememberSpeedPickIfNeeded(rate: 0)  // pause
        vm.rememberSpeedPickIfNeeded(rate: 1.0)  // stall recovery restores the effective speed
        vm.rememberSpeedPickIfNeeded(rate: 2.0)  // the app's own boost: defaultRate untouched
        #expect(saveCount == 0)
        #expect(vm.settings.channelPlaybackSpeeds.isEmpty)
    }

    @Test func liveStreamsAreNotRemembered() {
        let live = Video(id: "live", title: "T", channelTitle: "C", channelId: "UCnews", isLive: true)
        let vm = makePlayer(video: live)
        vm.player.defaultRate = 1.5
        vm.rememberSpeedPickIfNeeded(rate: 1.5)
        #expect(vm.settings.channelPlaybackSpeeds.isEmpty)
    }

    @Test func settingOffLeavesEverythingAsBefore() {
        let vm = PlaybackViewModel()
        vm.player.defaultRate = 1.25
        vm.settings.rememberSpeedPerChannel = false
        vm.settings.channelPlaybackSpeeds = ["UCpodcast": 1.5]
        vm.currentVideo = Video(id: "v1", title: "T", channelTitle: "C", channelId: "UCpodcast")
        vm.transportIsSystemOwned = true
        vm.syncDefaultRateWithEffectiveSpeed()
        vm.player.defaultRate = 1.75
        vm.rememberSpeedPickIfNeeded(rate: 1.75)
        #expect(vm.settings.channelPlaybackSpeeds == ["UCpodcast": 1.5])
        #expect(vm.player.defaultRate == 1.75)
    }

    @Test func settingOffKeepsTheMenuPickForTheAppsRateChanges() {
        let vm = makePlayer(remember: false)
        #expect(vm.effectivePlaybackSpeed == 1.0)
        vm.player.defaultRate = 1.5  // what AVKit's speed menu sets
        vm.rememberSpeedPickIfNeeded(rate: 1.5)
        #expect(vm.effectivePlaybackSpeed == 1.5)
        // The app's own rate changes and pauses are no pick.
        vm.rememberSpeedPickIfNeeded(rate: 0)
        vm.rememberSpeedPickIfNeeded(rate: 1.0)
        #expect(vm.effectivePlaybackSpeed == 1.5)
        vm.player.defaultRate = 1.0
        vm.rememberSpeedPickIfNeeded(rate: 1.0)
        #expect(vm.effectivePlaybackSpeed == 1.0)
        #expect(vm.settings.channelPlaybackSpeeds.isEmpty)
    }

    @Test func nextVideoStartsAtItsOwnChannelsSpeed() {
        let vm = makePlayer()
        vm.player.defaultRate = 1.5
        vm.rememberSpeedPickIfNeeded(rate: 1.5)
        // Next video, another channel: its first rate change resyncs instead of counting as a pick.
        vm.currentVideo = Video(id: "v2", title: "T", channelTitle: "C", channelId: "UCmusic")
        vm.rememberSpeedPickIfNeeded(rate: 1.5)
        #expect(vm.player.defaultRate == 1.0)
        #expect(vm.effectivePlaybackSpeed == 1.0)
        #expect(vm.settings.channelPlaybackSpeeds == ["UCpodcast": 1.5])
    }
}
