import AVKit
import ObjectiveC
import SmartTubeCore

private let scanLog = AppLogger(category: "NativePlayer")

/// Keeps the picture moving when the remote raises the scan speed in Apple's player.
///
/// AVKit starts the faster scan from the position its progress bar last drew, and scans without
/// a picture if the player is further from it than 1/30 s at the current scan speed plus 0.01 s.
/// The bar is drawn 30 times a second at most, so the player is often further: at 48× on most
/// presses (measured 2026-12-15 on an Apple TV, at 50 and 60 Hz). AVKit has no API for this, so
/// its scan method is wrapped to start from the player's own position.
@MainActor
enum TVScanStartCorrection {
    /// AVKit's scanning on tvOS 26 and later.
    static let scannerClassName = "AVStandardScanningDelegate"
    static let scanSelector = NSSelectorFromString("playerViewController:scanFromElapsedTime:rate:imageBlock:")
    /// The method's signature. With any other one, AVKit is left as it is.
    private static let typeEncoding = "q64@0:8@16{?=qiIq}24d48@?56"
    private static var installed = false

    static func installOnce() {
        guard !installed else { return }
        installed = true
        guard let scanner = NSClassFromString(scannerClassName), install(on: scanner) else {
            scanLog.error("AVKit's scan method is not the known one; fast scans may lose the picture")
            return
        }
    }

    /// Returns false, changing nothing, if `scanner` has no scan method with the known signature.
    static func install(on scanner: AnyClass) -> Bool {
        guard let method = class_getInstanceMethod(scanner, scanSelector),
            let encoding = method_getTypeEncoding(method), String(cString: encoding) == typeEncoding
        else { return false }
        typealias Scan = @convention(c) (AnyObject, Selector, AVPlayerViewController, CMTime, Double, AnyObject?) -> Int
        typealias ScanBlock = @convention(block) (AnyObject, AVPlayerViewController, CMTime, Double, AnyObject?) -> Int
        let original = unsafeBitCast(method_getImplementation(method), to: Scan.self)
        let corrected: ScanBlock = { scanner, controller, barTime, rate, imageBlock in
            let start = MainActor.assumeIsolated { startTime(barTime: barTime, player: controller.player) }
            return original(scanner, scanSelector, controller, start, rate, imageBlock)
        }
        method_setImplementation(method, imp_implementationWithBlock(corrected))
        return true
    }

    /// The bar's position counts unless the player is scanning: a paused player stays behind
    /// while the viewer moves the playhead.
    static func startTime(barTime: CMTime, player: AVPlayer?) -> CMTime {
        guard let player, abs(Double(player.rate)) > (AppSettings.availableSpeeds.max() ?? 1) else { return barTime }
        return player.currentTime()
    }
}
