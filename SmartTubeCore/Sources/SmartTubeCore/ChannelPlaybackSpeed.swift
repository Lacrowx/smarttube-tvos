import Foundation

// MARK: - ChannelPlaybackSpeed
//
// Settings › Player › Remember Speed per Channel: a speed picked in the player is kept for the
// video's channel (podcasts at 1.5×, music at 1×). Pure rules; the player applies them.

public enum ChannelPlaybackSpeed {

    /// Speeds closer than this are the same speed (Float rates from AVKit vs Double settings).
    static let tolerance = 0.005

    /// The speed a video plays at: its channel's remembered speed when the setting is on and
    /// the video isn't live, otherwise the global default (`AppSettings.playbackSpeed`).
    public static func effective(
        globalSpeed: Double,
        channelSpeeds: [String: Double],
        channelId: String?,
        rememberPerChannel: Bool,
        isLive: Bool
    ) -> Double {
        guard rememberPerChannel, !isLive, let channelId, !channelId.isEmpty,
            let speed = channelSpeeds[channelId], speed > 0
        else { return globalSpeed }
        return speed
    }

    /// `speeds` after the user picked `speed` for `channelId`: the global default removes the
    /// channel's entry, so the dictionary only ever holds channels with a non-default speed.
    public static func remembering(
        _ speed: Double, for channelId: String, in speeds: [String: Double], globalSpeed: Double
    ) -> [String: Double] {
        var result = speeds
        if same(speed, globalSpeed) {
            result.removeValue(forKey: channelId)
        } else {
            result[channelId] = speed
        }
        return result
    }

    /// The speed the user picked in Apple's speed menu, or `nil` when the rates don't show one.
    ///
    /// AVKit's speed menu sets `AVPlayer.defaultRate` (and the rate, while playing); the app's own
    /// rate changes (load, stall recovery, reloads, seeks) set only the rate, and the app sets
    /// `defaultRate` itself to `appliedDefaultRate`. So a pick is a `defaultRate` the app didn't
    /// set, once playback runs at it. A rate of 0 is a pause, never a pick.
    public static func userPick(rate: Float, defaultRate: Float, appliedDefaultRate: Float) -> Double? {
        guard rate > 0, defaultRate > 0 else { return nil }
        let picked = rounded(defaultRate)
        guard same(rounded(rate), picked), !same(picked, rounded(appliedDefaultRate)) else { return nil }
        return picked
    }

    /// A Float rate as the two-decimal speed the menus offer (1.35, not 1.3500000238).
    static func rounded(_ rate: Float) -> Double {
        (Double(rate) * 100).rounded() / 100
    }

    static func same(_ lhs: Double, _ rhs: Double) -> Bool {
        abs(lhs - rhs) < tolerance
    }
}
