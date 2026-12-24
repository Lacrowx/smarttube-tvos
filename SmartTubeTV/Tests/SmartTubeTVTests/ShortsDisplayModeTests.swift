import AVFoundation
import SwiftUI
import Testing

@testable import SmartTubeTV

@Suite("Shorts and the TV's display mode")
@MainActor
struct ShortsDisplayModeTests {
    @Test("A short leaves the TV in the mode of the menus")
    func keepsTheMode() {
        let short = AVPlayerItem(asset: AVMutableComposition())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.rootViewController = UIHostingController(
            rootView: PlayerAVLayerView(player: AVPlayer(playerItem: short)))
        window.isHidden = false
        window.layoutIfNeeded()
        // Attached once more, now that it has its player.
        let view = window.rootViewController?.view
        view?.removeFromSuperview()
        if let view { window.addSubview(view) }

        #expect(PlayerDisplayMatcher.shared.asset !== short.asset)
    }
}
