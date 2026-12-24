import Foundation
import Testing

@testable import SmartTubeCore

private func info(height: Int = 2160) -> PlayerInfo {
    let format = VideoFormat(
        label: "\(height)p", width: height * 16 / 9, height: height, fps: 30, mimeType: "video/webm",
        url: URL(string: "https://example.com/\(height)"))
    return PlayerInfo(
        video: Video(id: "v", title: "t", channelTitle: "c"), formats: [format], hlsURL: nil, dashURL: nil,
        captionTracks: [], trackingURLs: nil, endCards: [])
}

private actor Requests {
    private(set) var log: [String] = []
    func add(_ entry: String) { log.append(entry) }
}

private func network(
    streams: @escaping @Sendable (String) async throws -> PlayerInfo = { _ in info() },
    backups: [@Sendable (String) async throws -> PlayerInfo] = [],
    usesIPv4: Bool = false,
    signedIn: Bool? = nil,
    download: PlaybackCheck.Network.Download = .bitsPerSecond(200_000_000)
) -> PlaybackCheck.Network {
    PlaybackCheck.Network(
        streams: streams, backups: backups, usesIPv4: { usesIPv4 },
        signedInStreams: signedIn.map { works in { @Sendable _ in works } }, download: { _ in download })
}

private func finding(_ title: String, in findings: [PlaybackCheck.Finding]) -> PlaybackCheck.Finding? {
    findings.first { $0.title == title }
}

@Suite("Playback Check: YouTube")
struct PlaybackCheckNetworkTests {

    @Test("Everything served: streams up to 2160p, backups not asked, a fast download")
    func allWorking() async {
        let requests = Requests()
        let findings = await network(backups: [
            { id in
                await requests.add(id)
                return info()
            }
        ]).run()
        #expect(finding("Streams", in: findings)?.value == "Working, up to 2160p")
        #expect(finding("Streams", in: findings)?.status == .ok)
        #expect(finding("Backup Streams", in: findings)?.status == .notChecked)
        #expect(finding("Sign-In Streams", in: findings)?.status == .notChecked)
        #expect(finding("Video Servers", in: findings)?.value == "200 Mbit/s")
        #expect(await requests.log.isEmpty)
    }

    @Test("Served over IPv4 only: works, with a note")
    func overIPv4() async {
        let findings = await network(usesIPv4: true).run()
        #expect(finding("Streams", in: findings)?.status == .notice)
    }

    @Test("Refused network: backups are not asked and the sign-in is suggested")
    func refused() async {
        let requests = Requests()
        let findings = await network(
            streams: { _ in throw APIError.ipBlocked("bot") },
            backups: [
                { id in
                    await requests.add(id)
                    return info()
                }
            ]
        ).run()
        #expect(finding("Streams", in: findings)?.value == "Refused")
        #expect(finding("Streams", in: findings)?.status == .problem)
        #expect(finding("Backup Streams", in: findings)?.value == "Not checked")
        #expect(await requests.log.isEmpty)
        #expect(finding("Sign-In Streams", in: findings)?.status == .notice)
        #expect(finding("Video Servers", in: findings)?.status == .notChecked)
    }

    @Test("Main streams failing without a refusal: backups are asked")
    func mainFails() async {
        let findings = await network(
            streams: { _ in throw APIError.missingStreamURLs },
            backups: [{ _ in throw APIError.missingStreamURLs }, { _ in info() }]
        ).run()
        #expect(finding("Backup Streams", in: findings)?.value == "1 of 2 working")
    }

    @Test("No playable streams says an app update is probably needed")
    func noStreamURLs() async {
        let findings = await network(streams: { _ in throw APIError.missingStreamURLs }).run()
        #expect(finding("Streams", in: findings)?.value == "No playable streams")
    }

    @Test("A removed test video moves on to the next one")
    func removedVideo() async {
        let requests = Requests()
        let findings = await network(streams: { id in
            await requests.add(id)
            if id == "gone" { throw APIError.unavailable("Video unavailable") }
            return info()
        }).run(videoIds: ["gone", "next"])
        #expect(await requests.log == ["gone", "next"])
        #expect(finding("Streams", in: findings)?.status == .ok)
    }

    @Test("Offline: one finding says so and nothing else is asked")
    func offline() async {
        let findings = await network(streams: { _ in throw URLError(.notConnectedToInternet) }).run()
        #expect(finding("Streams", in: findings)?.value == "No connection")
        #expect(findings.dropFirst().allSatisfy { $0.status == .notChecked })
    }

    @Test("Sign-in streams that fail point to signing in again")
    func signedInFails() async {
        let findings = await network(signedIn: false).run()
        #expect(finding("Sign-In Streams", in: findings)?.status == .problem)
    }

    @Test("A slow download is a note, a refused one a problem")
    func downloads() async {
        let slow = await network(download: .bitsPerSecond(8_000_000)).run()
        #expect(finding("Video Servers", in: slow)?.status == .notice)
        let refused = await network(download: .refused(status: 403)).run()
        #expect(finding("Video Servers", in: refused)?.value == "Refused (HTTP 403)")
    }
}

@Suite("Playback Check: this Apple TV")
struct PlaybackCheckDeviceTests {

    private func device(
        _ model: String = "AppleTV11,1", height: Int = 2160, hdr: Bool = true, matchesContent: Bool = true,
        vp9: Bool = true, av1: Bool = false, codec: AppSettings.TVVideoCodec = .vp9
    ) -> PlaybackCheck.Device {
        PlaybackCheck.Device(
            modelIdentifier: model, displayHeight: height, hdrDisplay: hdr, matchesContent: matchesContent,
            vp9Decoder: vp9, av1Decoder: av1, codecSetting: codec)
    }

    @Test("A 4K HDR Apple TV with VP9 plays 2160p HDR")
    func fourKHDR() {
        let findings = device().findings
        #expect(finding("Model", in: findings)?.value == "Apple TV 4K (2nd generation)")
        #expect(finding("Display", in: findings)?.value == "4K HDR")
        #expect(finding("Video Decoding", in: findings)?.value == "VP9 and H.264")
        #expect(finding("Best Quality Here", in: findings)?.value == "2160p HDR (VP9)")
        #expect(findings.dropFirst().allSatisfy { $0.status == .ok })
    }

    @Test("Without VP9 the limit is 1080p, as a hardware note")
    func noVP9() {
        let findings = device("AppleTV5,3", vp9: false).findings
        #expect(finding("Model", in: findings)?.value == "Apple TV HD")
        #expect(finding("Video Decoding", in: findings)?.status == .notice)
        #expect(finding("Best Quality Here", in: findings)?.value == "1080p SDR")
    }

    @Test("A 1080p display mode is the limit, with how to change it")
    func displayMode() {
        let findings = device(height: 1080).findings
        #expect(finding("Display", in: findings)?.status == .notice)
        #expect(finding("Best Quality Here", in: findings)?.value == "1080p HDR (VP9)")
    }

    @Test("Match Content turned off is a notice that says where to turn it on")
    func contentMatching() {
        #expect(finding("Match Content", in: device().findings)?.value == "On")
        let off = finding("Match Content", in: device(matchesContent: false).findings)
        #expect(off?.value == "Off")
        #expect(off?.status == .notice)
        #expect(off?.detail?.contains("Settings → Video and Audio → Match Content") == true)
    }

    @Test("H.264 chosen on a VP9 Apple TV suggests VP9")
    func h264Chosen() {
        let best = finding("Best Quality Here", in: device(codec: .h264).findings)
        #expect(best?.value == "1080p SDR")
        #expect(best?.detail?.contains("Choose VP9") == true)
    }

    @Test("An AV1 Apple TV on VP9 mentions AV1")
    func av1Available() {
        let best = finding("Best Quality Here", in: device("AppleTV18,1", av1: true).findings)
        #expect(best?.value == "2160p HDR (VP9)")
        #expect(best?.detail?.contains("AV1") == true)
        // Auto plays it already where a video needs it.
        let auto = finding("Best Quality Here", in: device("AppleTV18,1", av1: true, codec: .auto).findings)
        #expect(auto?.value == "2160p HDR (VP9)")
        #expect(auto?.detail == nil)
    }

    @Test("An unknown model shows its identifier")
    func unknownModel() {
        #expect(finding("Model", in: device("AppleTV99,1").findings)?.value == "AppleTV99,1")
    }
}
