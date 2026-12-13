import Foundation
import Testing

@testable import SmartTubeIOSCore

@Suite("Remember speed per channel")
struct ChannelPlaybackSpeedTests {

    private let speeds = ["UCpodcast": 1.5]

    // MARK: Effective speed

    @Test func channelSpeedWinsWhenOn() {
        let speed = ChannelPlaybackSpeed.effective(
            globalSpeed: 1.0, channelSpeeds: speeds, channelId: "UCpodcast", rememberPerChannel: true, isLive: false)
        #expect(speed == 1.5)
    }

    @Test func otherChannelsUseTheGlobalSpeed() {
        let speed = ChannelPlaybackSpeed.effective(
            globalSpeed: 1.25, channelSpeeds: speeds, channelId: "UCmusic", rememberPerChannel: true, isLive: false)
        #expect(speed == 1.25)
    }

    @Test func unknownChannelUsesTheGlobalSpeed() {
        let none = ChannelPlaybackSpeed.effective(
            globalSpeed: 1.0, channelSpeeds: speeds, channelId: nil, rememberPerChannel: true, isLive: false)
        let empty = ChannelPlaybackSpeed.effective(
            globalSpeed: 1.0, channelSpeeds: ["": 2.0], channelId: "", rememberPerChannel: true, isLive: false)
        #expect(none == 1.0)
        #expect(empty == 1.0)
    }

    @Test func settingOffIgnoresRememberedSpeeds() {
        let speed = ChannelPlaybackSpeed.effective(
            globalSpeed: 1.0, channelSpeeds: speeds, channelId: "UCpodcast", rememberPerChannel: false, isLive: false)
        #expect(speed == 1.0)
    }

    @Test func liveStreamsUseTheGlobalSpeed() {
        let speed = ChannelPlaybackSpeed.effective(
            globalSpeed: 1.0, channelSpeeds: speeds, channelId: "UCpodcast", rememberPerChannel: true, isLive: true)
        #expect(speed == 1.0)
    }

    // MARK: Remembering

    @Test func pickIsRememberedForThatChannelOnly() {
        let result = ChannelPlaybackSpeed.remembering(1.75, for: "UCmusic", in: speeds, globalSpeed: 1.0)
        #expect(result == ["UCpodcast": 1.5, "UCmusic": 1.75])
    }

    @Test func pickReplacesTheChannelsSpeed() {
        let result = ChannelPlaybackSpeed.remembering(2.0, for: "UCpodcast", in: speeds, globalSpeed: 1.0)
        #expect(result == ["UCpodcast": 2.0])
    }

    @Test func pickingTheGlobalSpeedRemovesTheEntry() {
        let result = ChannelPlaybackSpeed.remembering(1.0, for: "UCpodcast", in: speeds, globalSpeed: 1.0)
        #expect(result.isEmpty)
        // Float-rounded rates count as the same speed.
        let rounded = ChannelPlaybackSpeed.remembering(
            Double(Float(1.35)), for: "UCpodcast", in: speeds, globalSpeed: 1.35)
        #expect(rounded.isEmpty)
    }

    @Test func pickingTheGlobalSpeedForAnUnknownChannelAddsNothing() {
        let result = ChannelPlaybackSpeed.remembering(1.0, for: "UCnew", in: [:], globalSpeed: 1.0)
        #expect(result.isEmpty)
    }

    // MARK: Telling a pick from a pause or the app's own rate change

    @Test func speedMenuPickIsDetected() {
        #expect(ChannelPlaybackSpeed.userPick(rate: 1.5, defaultRate: 1.5, appliedDefaultRate: 1.0) == 1.5)
        // Rounded to the menu's two decimals.
        #expect(ChannelPlaybackSpeed.userPick(rate: 1.35, defaultRate: 1.35, appliedDefaultRate: 1.0) == 1.35)
    }

    @Test func pauseIsNeverAPick() {
        #expect(ChannelPlaybackSpeed.userPick(rate: 0, defaultRate: 1.5, appliedDefaultRate: 1.0) == nil)
    }

    @Test func appRateChangesAreNotAPick() {
        // Stall recovery / reload / seek restore the effective speed: defaultRate is the app's.
        #expect(ChannelPlaybackSpeed.userPick(rate: 1.5, defaultRate: 1.5, appliedDefaultRate: 1.5) == nil)
        // The rate the app set while defaultRate still says something else (e.g. hold to 2×).
        #expect(ChannelPlaybackSpeed.userPick(rate: 2.0, defaultRate: 1.0, appliedDefaultRate: 1.0) == nil)
    }

    @Test func pickWhilePausedCountsOncePlaybackRunsAtIt() {
        #expect(ChannelPlaybackSpeed.userPick(rate: 0, defaultRate: 1.75, appliedDefaultRate: 1.0) == nil)
        #expect(ChannelPlaybackSpeed.userPick(rate: 1.0, defaultRate: 1.75, appliedDefaultRate: 1.0) == nil)
        #expect(ChannelPlaybackSpeed.userPick(rate: 1.75, defaultRate: 1.75, appliedDefaultRate: 1.0) == 1.75)
    }

    @Test func zeroDefaultRateIsIgnored() {
        #expect(ChannelPlaybackSpeed.userPick(rate: 1.0, defaultRate: 0, appliedDefaultRate: 1.0) == nil)
    }

    // MARK: Settings

    @Test func defaults() {
        let settings = AppSettings()
        #expect(settings.rememberSpeedPerChannel)
        #expect(settings.channelPlaybackSpeeds.isEmpty)
    }

    @Test func settingsRoundTrip() throws {
        var settings = AppSettings()
        settings.rememberSpeedPerChannel = false
        settings.channelPlaybackSpeeds = ["UCpodcast": 1.5, "UCtalk": 1.25]
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded.rememberSpeedPerChannel == false)
        #expect(decoded.channelPlaybackSpeeds == ["UCpodcast": 1.5, "UCtalk": 1.25])
    }

    @Test func oldSettingsGetTheDefaults() throws {
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"playbackSpeed": 1.25}"#.utf8))
        #expect(decoded.playbackSpeed == 1.25)
        #expect(decoded.rememberSpeedPerChannel)
        #expect(decoded.channelPlaybackSpeeds.isEmpty)
    }

    @Test func malformedSpeedsFallBackToEmpty() throws {
        let json = #"{"channelPlaybackSpeeds": "oops", "rememberSpeedPerChannel": false}"#
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(decoded.channelPlaybackSpeeds.isEmpty)
        #expect(decoded.rememberSpeedPerChannel == false)
    }
}
