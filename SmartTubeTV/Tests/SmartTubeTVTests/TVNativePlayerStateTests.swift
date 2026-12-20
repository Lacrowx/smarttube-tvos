import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Transport bar menus")
@MainActor
struct TVNativePlayerStateTests {
    private func state() -> TVNativePlayerState {
        TVNativePlayerState(vm: PlaybackViewModel(), video: PlaybackFixtures.video("v"), settings: AppSettings())
    }

    @Test("A skip button, an Up Next card or a new description leaves the menus as they are")
    func changesTheMenusDontShow() {
        let before = state()
        var after = before
        after.description = "Updated description"
        after.upNextVideoId = "next"
        after.endScreenPickCount = 4
        after.endScreenPick = 1
        after.upSkipsToNextChapter = true

        #expect(after != before)
        #expect(after.menuState == before.menuState)
    }

    @Test("A like changes the menus")
    func likeChangesTheMenus() {
        let before = state()
        var after = before
        after.likeStatus = .like

        #expect(after.menuState != before.menuState)
    }

    @Test("The QR code's button shows while it is chosen and the phone page is on")
    func phoneCodeButton() {
        var settings = AppSettings()
        func offersPhoneCode() -> Bool {
            TVNativePlayerState(vm: PlaybackViewModel(), video: PlaybackFixtures.video("v"), settings: settings)
                .offersPhoneCode
        }
        #expect(offersPhoneCode())
        settings.phoneCodePlacement = .corner
        #expect(!offersPhoneCode())
        settings.phoneCodePlacement = .controls
        settings.phonePageEnabled = false
        #expect(!offersPhoneCode())
    }

    @Test("After the player moved on, the menus are the new video's")
    func menusOfTheNextVideo() {
        let vm = PlaybackViewModel()
        var opened = PlaybackFixtures.video("opened")
        opened.channelId = "UCopened"
        vm.currentVideo = PlaybackFixtures.video("next")

        let state = TVNativePlayerState(vm: vm, video: opened, settings: AppSettings())

        #expect(!state.hasChannel)
    }

    @Test("Shuffle is there for a video of the queue, also once YouTube's answer for it arrived")
    func shuffleInTheQueue() {
        let vm = PlaybackViewModel()
        var queued = PlaybackFixtures.video("queued")
        queued.playlistId = CurrentQueueStore.playlistID
        vm.currentVideo = queued
        vm.playerInfo = PlaybackFixtures.streamlessInfo("queued", from: "iOS")

        #expect(TVNativePlayerState(vm: vm, video: queued, settings: AppSettings()).queueShuffle != nil)
    }
}
