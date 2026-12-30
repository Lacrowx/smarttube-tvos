import AVKit
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Going back to a skipped segment")
@MainActor
struct UndoSkipTests {
    /// A player of a 100 s video where sponsors are skipped and self-promotion has a Skip button.
    private func player(
        _ segments: [SponsorSegment], whenVideoEnds: AppSettings.VideoEndAction = .stop
    ) -> PlaybackViewModel {
        let vm = PlaybackViewModel()
        var settings = AppSettings()
        settings.sponsorBlockEnabled = true
        settings.sponsorBlockActions = [.sponsor: .skip, .selfPromo: .showToast]
        settings.whenVideoEnds = whenVideoEnds
        vm.updateSettings(settings)
        vm.duration = 100
        vm.sponsorSegments = segments
        // No item to seek in: the skip counts as done at once.
        vm.session.sponsorBlock.player = nil
        vm.session.sponsorBlock.delegate = vm
        return vm
    }

    private func sponsor(_ start: Double, _ end: Double) -> SponsorSegment {
        SponsorSegment(id: UUID(), start: start, end: end, category: .sponsor)
    }

    @Test("After a skip the button is there for eight seconds of the video")
    func buttonGoesAway() {
        let vm = player([sponsor(10, 30)])
        #expect(vm.segmentButton == nil)

        vm.checkSponsorSkip(at: 10)
        #expect(vm.segmentButton == .goBack)
        vm.checkSponsorSkip(at: 37.5)
        #expect(vm.segmentButton == .goBack)
        vm.checkSponsorSkip(at: 38)
        #expect(vm.segmentButton == nil)
    }

    @Test("The transport bar's button stays after that, until it is used")
    func transportBarButtonStays() {
        let vm = player([sponsor(10, 30)])
        #expect(!vm.canReturnToSkipped)
        vm.checkSponsorSkip(at: 10)
        vm.checkSponsorSkip(at: 70)
        #expect(vm.canReturnToSkipped)

        vm.press(.goBack)
        #expect(!vm.canReturnToSkipped)
        #expect(vm.isPlaying)
        #expect(!vm.checkSponsorSkip(at: 10))
        vm.stop()
    }

    @Test("Over the transport bar the button shows on the scrubber of a playing video only")
    func buttonOverTheTransportBar() {
        let vm = player([sponsor(10, 30)])
        vm.checkSponsorSkip(at: 10)
        let model = TVNativeOverlayModel()
        #expect(model.showsSegmentButton(for: vm))
        model.transportBarVisible = true
        model.videoOrScrubberFocused = true
        vm.isPlaying = true
        #expect(model.showsSegmentButton(for: vm))
        vm.isPlaying = false
        #expect(!model.showsSegmentButton(for: vm))
        vm.isPlaying = true
        model.videoOrScrubberFocused = false
        #expect(!model.showsSegmentButton(for: vm))
    }

    @Test("Moving elsewhere in the video takes the button away")
    func seekingAway() {
        let vm = player([sponsor(10, 30)])
        vm.checkSponsorSkip(at: 10)
        vm.checkSponsorSkip(at: 5)
        #expect(vm.segmentButton == nil)
    }

    @Test("The segment gone back to plays, with a Skip button")
    func returnedSegmentPlays() {
        let vm = player([sponsor(10, 30)])
        vm.checkSponsorSkip(at: 10)

        vm.press(.goBack)
        #expect(vm.segmentButton == nil)

        #expect(!vm.checkSponsorSkip(at: 10))
        #expect(vm.segmentButton == .skip)
        #expect(!vm.checkSponsorSkip(at: 29))
        #expect(!vm.checkSponsorSkip(at: 30))
        #expect(vm.segmentButton == nil)
    }

    @Test("Going back comes before the Skip button of the segment playback went on in")
    func goBackComesFirst() {
        let vm = player([
            sponsor(10, 30), SponsorSegment(id: UUID(), start: 5, end: 60, category: .selfPromo),
        ])
        vm.checkSponsorSkip(at: 10)
        vm.checkSponsorSkip(at: 31)
        #expect(vm.segmentButton == .goBack)
        vm.checkSponsorSkip(at: 40)
        #expect(vm.segmentButton == .skip)
    }

    @Test("The Skip button's skip can be undone as well")
    func undoAfterTheSkipButton() {
        let vm = player([SponsorSegment(id: UUID(), start: 10, end: 30, category: .selfPromo)])
        vm.checkSponsorSkip(at: 15)
        #expect(vm.segmentButton == .skip)

        vm.press(.skip)
        #expect(vm.segmentButton == .goBack)
        vm.checkSponsorSkip(at: 37.5)
        #expect(vm.segmentButton == .goBack)
        vm.checkSponsorSkip(at: 38)
        #expect(vm.segmentButton == nil)
        #expect(vm.canReturnToSkipped)
    }

    @Test("Skip up to the end of the video can be undone, also while time updates still come from the segment")
    func undoAfterSkippingToTheEnd() {
        let vm = player([SponsorSegment(id: UUID(), start: 80, end: 100, category: .selfPromo)])
        vm.checkSponsorSkip(at: 85)
        vm.press(.skip)
        vm.videoEnded = true
        vm.checkSponsorSkip(at: 85.5)
        #expect(vm.segmentButton == .goBack)
        vm.stop()
    }

    @Test("A skip that ended the video can be undone once nothing else is on offer")
    func undoAfterTheEnd() {
        let vm = player([sponsor(80, 100)])
        vm.checkSponsorSkip(at: 80)
        vm.upNext = UpNextCountdown(video: PlaybackFixtures.video("next"), secondsLeft: 8)
        #expect(vm.segmentButton == nil)

        vm.cancelUpNext()
        vm.videoEnded = true
        #expect(vm.segmentButton == .goBack)
        vm.press(.goBack)

        #expect(!vm.videoEnded)
        #expect(vm.isPlaying)
        #expect(!vm.checkSponsorSkip(at: 80))
        vm.stop()
    }

    @Test("A looping video that starts over offers the skipped end")
    func undoAfterALoop() {
        let vm = player([sponsor(80, 100)], whenVideoEnds: .loop)
        vm.checkSponsorSkip(at: 80)
        vm.checkSponsorSkip(at: 1)
        #expect(vm.segmentButton == .goBack)
        vm.press(.goBack)
        #expect(!vm.checkSponsorSkip(at: 80))
    }

    @Test("Select goes back; under Apple's controls the press is theirs")
    func selectGoesBack() throws {
        let vm = player([sponsor(10, 30)])
        let coordinator = TVNativePlayerView.Coordinator(services: AppServices())
        let controller = AVPlayerViewController()
        coordinator.attach(controller: controller, player: vm.player)
        defer { coordinator.detach() }
        let video = PlaybackFixtures.video("current")
        #expect(controller.transportBarCustomMenuItems.isEmpty)
        let actions = TVNativePlayerActions(
            toggleAudioOnly: {}, toggleQueueShuffle: {}, openChannel: {}, openPage: { _ in },
            saveChannelPlaybackSpeeds: { _, _ in })
        func apply() {
            let state = TVNativePlayerState(vm: vm, video: video, settings: vm.settings)
            coordinator.apply(state, vm: vm, actions: actions, video: video)
        }
        apply()
        // A skip while a transport bar button has focus doesn't move the buttons under it.
        coordinator.overlayModel.focusedControl = TVNativeFocusedControl(label: "Like", frame: .zero)
        vm.checkSponsorSkip(at: 10)
        apply()
        #expect(controller.transportBarCustomMenuItems.first?.title == "Like")
        coordinator.focusMoved(to: nil)

        #expect(controller.transportBarCustomMenuItems.first?.title == "Undo Skip")

        coordinator.overlayModel.transportBarVisible = true
        #expect(coordinator.selectAction() == nil)
        coordinator.overlayModel.transportBarVisible = false
        let select = try #require(coordinator.selectAction())
        select()

        #expect(vm.session.sponsorBlock.skippedRange == nil)
        #expect(!vm.checkSponsorSkip(at: 10))
    }
}
