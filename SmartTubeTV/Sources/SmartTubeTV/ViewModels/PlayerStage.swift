import AVFoundation

/// Owns the `AVPlayer`. Every route and quality switch puts its item in through here.
@MainActor
final class PlayerStage: PlayerItemSwappable {
    let player = AVPlayer()

    func replaceCurrentItem(with item: AVPlayerItem?) {
        player.replaceCurrentItem(with: item)
    }
}
