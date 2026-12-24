import AVFoundation
import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// A stream attempt swaps its item in before it knows the item plays: when the upgrade from the
// progressive file fails, the progressive item must come back. (A failing attempt that needs no
// network waits out the 30 s item timeout, so these start from what it leaves behind.)
@Suite("Upgrade from the progressive file")
@MainActor
struct ProgressiveUpgradeTests {
    private func playerOnProgressiveFile() async throws -> (PlaybackViewModel, AVPlayerItem) {
        let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
        vm.currentVideo = PlaybackFixtures.video("v")
        let progressive = AVPlayerItem(url: try PlaybackFixtures.localAudioFile(seconds: 1))
        vm.player.replaceCurrentItem(with: progressive)
        for await status in progressive.statusStream(timeout: .seconds(10)) where status != .unknown { break }
        try #require(progressive.status == .readyToPlay)
        return (vm, progressive)
    }

    @Test("A failed upgrade puts the progressive file back")
    func failedUpgradeRestoresProgressiveItem() async throws {
        let (vm, progressive) = try await playerOnProgressiveFile()
        let load = vm.session
        vm.player.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")))

        vm.restoreProgressiveItem(progressive, for: load)

        #expect(vm.player.currentItem === progressive)
    }

    @Test("A failed upgrade leaves a newer load's item in place")
    func failedUpgradeKeepsNewerLoad() async throws {
        let (vm, progressive) = try await playerOnProgressiveFile()
        let load = vm.session
        let newer = AVPlayerItem(url: URL(fileURLWithPath: "/dev/null"))
        vm.player.replaceCurrentItem(with: newer)
        vm.session = PlaybackSession()

        vm.restoreProgressiveItem(progressive, for: load)

        #expect(vm.player.currentItem === newer)
    }

    @Test("The qualities of a failed upgrade stay in the menu, to try again")
    func failedUpgradeKeepsMenu() async throws {
        let player = ScriptedPlayer(items: [.failed])
        let vm = player.vm
        vm.currentVideo = PlaybackFixtures.video("v")
        let files = [
            ScriptedMedia.h264(1080, url: try ScriptedMedia.copy("video.mp4")),
            ScriptedMedia.audio(url: try ScriptedMedia.copy("audio.m4a")),
        ]
        await player.api.answer(.androidVR, for: "v", with: ScriptedMedia.answer("v", formats: files))

        await vm.session.run(.upgrade) { [load = vm.session] in await vm.upgradeToAdaptive(for: load) }.value

        #expect(player.statuses.items.count == 1)
        #expect(vm.availableFormats.map(\.height) == [1080])
        #expect(vm.playerInfo?.formats.count == 2)
        vm.close()
    }

    @Test("An upgrade that fails after the next video started keeps that video's resume position")
    func lateFailureKeepsNextVideosPosition() async throws {
        let api = FakePlaybackAPI()
        let first = PlaybackFixtures.video("first")
        let noMedia = URL(fileURLWithPath: "/dev/null")
        let formats = [
            VideoFormat(
                label: "1080p", width: 1920, height: 1080, fps: 30, mimeType: "video/mp4; codecs=\"avc1.640028\"",
                url: noMedia),
            VideoFormat(
                label: "audio", width: 0, height: 0, fps: 0, mimeType: "audio/mp4; codecs=\"mp4a.40.2\"",
                url: noMedia),
        ]
        await api.answer(
            .androidVR, for: first.id,
            with: .success(
                PlayerInfo(
                    video: first, formats: formats, hlsURL: nil, dashURL: nil, captionTracks: [], trackingURLs: nil,
                    endCards: [])))
        let vm = PlaybackFixtures.player(api: api)
        vm.currentVideo = first
        let upgrade = vm.session.run(.upgrade) { [load = vm.session] in await vm.upgradeToAdaptive(for: load) }
        // Set just before the upgrade opens its files.
        await waitUntil { vm.isQualityChangePending }

        vm.session = PlaybackSession(of: PlaybackFixtures.video("second"))
        vm.session.savedPositionToRestore = 600
        await upgrade.value

        #expect(vm.session.savedPositionToRestore == 600)
    }

    @Test("The progressive file put back after a failed upgrade still loads through its server")
    func restoredFileKeepsItsServer() async throws {
        let player = ScriptedPlayer(items: [.ready, .failed])
        let file = try #require(URL(string: "https://rr4---sn-aaaa.googlevideo.com/videoplayback/video.mp4"))
        await player.api.onlyOverIPv4 { $0 == file }
        player.http.answer(file, status: 206, with: try ScriptedMedia.data("video.mp4"))
        let vm = player.vm
        vm.currentVideo = PlaybackFixtures.video("v")
        let load = vm.session
        let route = ProgressiveRoute(
            attempt: StreamAttempt(.androidVR, .firstChoice),
            info: PlaybackFixtures.streamlessInfo("v", from: "Android"),
            file: file)
        try #require(await vm.play(route, for: load))
        let progressive = try #require(load.stream)
        let server = try #require(progressive.ipv4Server)
        let files = [
            ScriptedMedia.h264(1080, url: try ScriptedMedia.copy("video.mp4")),
            ScriptedMedia.audio(url: try ScriptedMedia.copy("audio.m4a")),
        ]
        await player.api.answer(.androidVR, for: "v", with: ScriptedMedia.answer("v", formats: files))

        await load.run(.upgrade) { await vm.upgradeToAdaptive(for: load) }.value

        #expect(player.statuses.items.count == 2)
        #expect(vm.player.currentItem === progressive.item)
        #expect(load.stream === progressive)
        #expect(server.address(of: file) != file)
        vm.close()
        #expect(server.address(of: file) == file)
    }
}
