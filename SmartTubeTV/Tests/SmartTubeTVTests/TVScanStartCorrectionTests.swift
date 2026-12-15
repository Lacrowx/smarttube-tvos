import AVKit
import Testing

@testable import SmartTubeTV

/// A player at a set position and rate.
private final class FixedPlayer: AVPlayer, @unchecked Sendable {
    private let fixedRate: Float
    private let position: CMTime

    init(rate: Float, position: Double) {
        fixedRate = rate
        self.position = CMTime(seconds: position, preferredTimescale: 600)
        super.init()
    }

    override var rate: Float {
        get { fixedRate }
        set {}
    }
    override func currentTime() -> CMTime { position }
}

/// Has AVKit's scan method and keeps what it was called with.
private final class FakeScanner: NSObject {
    var start: Double?
    var rate: Double?

    @objc(playerViewController:scanFromElapsedTime:rate:imageBlock:)
    dynamic func scan(
        _ controller: AVPlayerViewController, from start: CMTime, rate: Double, imageBlock: (() -> Void)?
    ) -> Int {
        self.start = start.seconds
        self.rate = rate
        imageBlock?()
        return 7
    }
}

private final class ChangedScanner: NSObject {
    @objc(playerViewController:scanFromElapsedTime:rate:imageBlock:)
    dynamic func scan(
        _ controller: AVPlayerViewController, from start: Double, rate: Double, imageBlock: (() -> Void)?
    ) -> Int { 7 }
}

@Suite("Scan start correction")
@MainActor
struct TVScanStartCorrectionTests {
    private let barTime = CMTime(seconds: 100, preferredTimescale: 600)

    @Test("A faster scan starts where the player is", arguments: [Float(8), 48, 96, -48])
    func scanningUsesThePlayer(rate: Float) {
        let start = TVScanStartCorrection.startTime(
            barTime: barTime, player: FixedPlayer(rate: rate, position: 102))
        #expect(start.seconds == 102)
    }

    @Test("A scan from pause or normal playback starts where the bar is", arguments: [Float(0), 1, 2])
    func otherwiseUsesTheBar(rate: Float) {
        let start = TVScanStartCorrection.startTime(
            barTime: barTime, player: FixedPlayer(rate: rate, position: 102))
        #expect(start.seconds == 100)
    }

    @Test("Without a player the bar's position stays")
    func noPlayer() {
        #expect(TVScanStartCorrection.startTime(barTime: barTime, player: nil).seconds == 100)
    }

    @Test("The wrapped method gets the corrected start and everything else unchanged")
    func wrapsTheMethod() {
        #expect(TVScanStartCorrection.install(on: FakeScanner.self))
        let scanner = FakeScanner()
        let controller = AVPlayerViewController()
        controller.player = FixedPlayer(rate: 48, position: 102)
        var imageShown = false

        let result = scanner.scan(controller, from: barTime, rate: 96) { imageShown = true }

        #expect(scanner.start == 102)
        #expect(scanner.rate == 96)
        #expect(imageShown)
        #expect(result == 7)
    }

    @Test("A method with another signature is left alone")
    func leavesAChangedMethodAlone() {
        #expect(!TVScanStartCorrection.install(on: ChangedScanner.self))
        #expect(!TVScanStartCorrection.install(on: NSObject.self))
    }

    @Test("This tvOS has the method the correction wraps")
    func avkitHasTheMethod() throws {
        let scanner = try #require(NSClassFromString(TVScanStartCorrection.scannerClassName))
        #expect(TVScanStartCorrection.install(on: scanner))
    }
}
