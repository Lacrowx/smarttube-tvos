import AVFoundation
import SmartTubeCore
import os

private let speedLog = Logger(subsystem: appSubsystem, category: "ChannelSpeed")

// MARK: - Playback speed (Settings › Player › Remember Speed per Channel)
//
// Every place that starts or restores playback sets `player.rate` to `effectivePlaybackSpeed`:
// the channel's remembered speed, or the global Playback Speed. A speed picked in Apple's speed
// menu (tvOS player) is remembered for the channel; it is told apart from the app's own rate
// changes through `AVPlayer.defaultRate` (see `ChannelPlaybackSpeed.userPick`).

extension PlaybackViewModel {

    /// The speed the playing video should run at. With Remember Speed per Channel off this is
    /// the speed picked in Apple's speed menu, else `settings.playbackSpeed`.
    var effectivePlaybackSpeed: Double {
        if !settings.rememberSpeedPerChannel, let speedMenuPick { return speedMenuPick }
        return ChannelPlaybackSpeed.effective(
            globalSpeed: settings.playbackSpeed,
            channelSpeeds: settings.channelPlaybackSpeeds,
            channelId: currentChannelId,
            rememberPerChannel: settings.rememberSpeedPerChannel,
            isLive: isCurrentVideoLive)
    }

    private var isCurrentVideoLive: Bool {
        (playerInfo?.video.isLive ?? currentVideo?.isLive) == true
    }

    /// Points `player.defaultRate` (what AVKit's play button and speed menu use) at the effective
    /// speed when the video, its channel or that speed changed. Only with the setting on: off,
    /// the app never touches `defaultRate`, as before.
    func syncDefaultRateWithEffectiveSpeed() {
        guard settings.rememberSpeedPerChannel else { return }
        let speed = effectivePlaybackSpeed
        let key = "\(currentVideo?.id ?? "")|\(currentChannelId ?? "")|\(isCurrentVideoLive)|\(speed)"
        guard key != defaultRateSyncKey else { return }
        defaultRateSyncKey = key
        appliedDefaultRate = Float(speed)
        player.defaultRate = Float(speed)
        let videoId = currentVideo?.id ?? "-"
        speedLog.notice("[speed] default rate \(speed, privacy: .public)× for \(videoId, privacy: .public)")
    }

    /// Called on every `player.rate` change: remembers a speed the user picked in Apple's speed
    /// menu for the playing video's channel. Pauses (rate 0) and the app's own rate changes
    /// (load, stall recovery, reloads, quality switches) are never a pick.
    func rememberSpeedPickIfNeeded(rate: Float) {
        guard transportIsSystemOwned, currentVideo != nil else { return }
        guard settings.rememberSpeedPerChannel else {
            rememberSpeedMenuPick(rate: rate)
            return
        }
        let previousKey = defaultRateSyncKey
        syncDefaultRateWithEffectiveSpeed()
        // A new video (or channel): the menu's speed is the app's, not a pick.
        guard defaultRateSyncKey == previousKey else { return }
        guard !isQualityChangePending,
            let picked = ChannelPlaybackSpeed.userPick(
                rate: rate, defaultRate: player.defaultRate, appliedDefaultRate: appliedDefaultRate)
        else { return }
        appliedDefaultRate = Float(picked)
        guard !isCurrentVideoLive, let channelId = currentChannelId else {
            speedLog.notice("[speed] picked \(picked, privacy: .public)× — not remembered (live or no channel)")
            return
        }
        let speeds = ChannelPlaybackSpeed.remembering(
            picked, for: channelId, in: settings.channelPlaybackSpeeds, globalSpeed: settings.playbackSpeed)
        settings.channelPlaybackSpeeds = speeds
        settings.channelPlaybackSpeedNames[channelId] = speeds[channelId] == nil ? nil : currentChannelTitle
        // The effective speed is now the pick: record it as synced so it isn't re-applied.
        syncDefaultRateWithEffectiveSpeed()
        saveChannelPlaybackSpeeds?(speeds, settings.channelPlaybackSpeedNames)
        let outcome = speeds[channelId] != nil ? "remembered" : "back to default"
        speedLog.notice(
            "[speed] \(picked, privacy: .public)× for \(channelId, privacy: .public): \(outcome, privacy: .public)")
    }

    /// With the setting off: keeps a speed-menu pick for this player, so the app's own rate
    /// changes (a quality switch, a reload, the next video) don't drop it while the menu still
    /// shows it. The app never sets `defaultRate` then, so one other than the last pick (or
    /// AVPlayer's own 1×) is the menu's.
    private func rememberSpeedMenuPick(rate: Float) {
        guard !isQualityChangePending,
            let picked = ChannelPlaybackSpeed.userPick(
                rate: rate, defaultRate: player.defaultRate, appliedDefaultRate: Float(speedMenuPick ?? 1))
        else { return }
        speedMenuPick = picked
        speedLog.notice("[speed] picked \(picked, privacy: .public)× — kept for this player")
    }
}
