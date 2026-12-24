import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - AppSettingsMigrationTests
//
// User settings must survive an app update that adds or renames an AppSettings property.
// The synthesized Codable init(from:) throws on any missing non-Optional key, and SettingsStore's `try?` then
// falls back to a fresh AppSettings(), wiping every preference. The custom init(from:) uses decodeIfPresent
// with per-field defaults instead.

@Suite("AppSettings forward-compatible decoding (#181)")
struct AppSettingsMigrationTests {

    // MARK: - Missing new field → default, other fields preserved

    /// Stored by an old version that lacks a field added later (e.g. `tvRecommendedAge`).
    @Test("Old JSON missing new field decodes successfully with stored values preserved")
    func oldJSONMissingNewFieldDecodeSucceeds() throws {
        // JSON without `tvRecommendedAge` (a field added in a later version), with keys of
        // removed settings (`enabledSections`, `settingsVersion`, …) that must be ignored.
        let json = """
            {
                "preferredQuality": "1080p",
                "playbackSpeed": 1.5,
                "autoplayEnabled": false,
                "backgroundPlaybackEnabled": false,
                "landscapeAlwaysPlay": true,
                "pipEnabled": false,
                "miniPlayerEnabled": true,
                "seekBackSeconds": 15,
                "seekForwardSeconds": 45,
                "controlsHideTimeout": 6,
                "videoGravityMode": "fill",
                "loopEnabled": true,
                "shuffleEnabled": false,
                "defaultSection": "subscriptions",
                "compactThumbnails": true,
                "hideShorts": true,
                "perDeviceRecommendationsEnabled": false,
                "themeName": "Dark",
                "enabledSections": ["home", "subscriptions"],
                "historyState": "disabled",
                "sponsorBlockEnabled": false,
                "sponsorBlockActions": {},
                "sponsorBlockMinSegmentDuration": 2.5,
                "sponsorBlockExcludedChannels": {},
                "deArrowEnabled": true,
                "audioOnlyMode": true,
                "preferH264": true,
                "iCloudSyncEnabled": true,
                "settingsVersion": 1
            }
            """.data(using: .utf8)!

        let settings = try JSONDecoder().decode(AppSettings.self, from: json)

        #expect(settings.preferredQuality == .q1080)
        #expect(settings.playbackSpeed == 1.5)
        #expect(settings.controlsHideTimeout == 6)
        #expect(settings.whenVideoEnds == .loop)
        #expect(settings.hideShorts == true)
        #expect(settings.themeName == .dark)
        #expect(settings.historyState == .disabled)
        #expect(settings.sponsorBlockEnabled == false)
        #expect(settings.sponsorBlockMinSegmentDuration == 2.5)
        #expect(settings.deArrowEnabled == true)
        // DeArrow thumbnails send the video ID, so they stay off until turned on.
        #expect(settings.deArrowThumbnailsEnabled == false)
        #expect(settings.audioOnlyMode == true)
        #expect(settings.tvRecommendedAge == .anyTime)
    }

    // MARK: - Type-mismatched field → default for that field, others preserved

    /// Simulates a field whose stored type no longer matches (e.g. Bool stored where Int expected).
    /// Only the mismatched field should fall to its default; all other fields must be preserved.
    @Test("Type-mismatched field falls to default, all other fields preserved")
    func typeMismatchedFieldFallsToDefault() throws {
        // controlsHideTimeout stored as a string (invalid) — was Int
        let json = """
            {
                "preferredQuality": "720p",
                "playbackSpeed": 2.0,
                "autoplayEnabled": true,
                "backgroundPlaybackEnabled": false,
                "landscapeAlwaysPlay": false,
                "pipEnabled": true,
                "miniPlayerEnabled": true,
                "seekBackSeconds": 10,
                "seekForwardSeconds": 30,
                "controlsHideTimeout": "bad_value",
                "videoGravityMode": "fit",
                "loopEnabled": false,
                "shuffleEnabled": false,
                "defaultSection": "home",
                "compactThumbnails": false,
                "hideShorts": false,
                "perDeviceRecommendationsEnabled": true,
                "themeName": "System",
                "enabledSections": [],
                "historyState": "enabled",
                "sponsorBlockEnabled": true,
                "sponsorBlockActions": {},
                "sponsorBlockMinSegmentDuration": 0,
                "sponsorBlockExcludedChannels": {},
                "deArrowEnabled": false,
                "audioOnlyMode": false,
                "preferH264": false,
                "iCloudSyncEnabled": false,
                "settingsVersion": 1
            }
            """.data(using: .utf8)!

        let settings = try JSONDecoder().decode(AppSettings.self, from: json)

        #expect(
            settings.controlsHideTimeout == 4,
            "Type-mismatched field must fall to its default, not crash/reset all settings")

        #expect(settings.preferredQuality == .q720)
        #expect(settings.playbackSpeed == 2.0)
    }

    @Test("An audio language saved while it hardly ever applied doesn't turn on dubs; one picked since stays")
    func audioLanguageStartsAtOriginal() throws {
        let old = Data(#"{"preferredAudioLanguage": "de", "hideShorts": true}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: old)
        #expect(settings.preferredAudioLanguage == nil)
        #expect(settings.hideShorts)

        var picked = AppSettings()
        picked.preferredAudioLanguage = "de"
        let saved = try JSONEncoder().encode(picked)
        #expect(try JSONDecoder().decode(AppSettings.self, from: saved).preferredAudioLanguage == "de")
    }

    @Test(
        "The Loop, Autoplay and Shuffle switches of older versions become one choice",
        arguments: [
            ("{}", .playNext),
            (#"{"autoplayEnabled": true, "loopEnabled": false, "shuffleEnabled": false}"#, .playNext),
            (#"{"autoplayEnabled": true, "loopEnabled": false, "shuffleEnabled": true}"#, .shuffle),
            (#"{"autoplayEnabled": false, "loopEnabled": false, "shuffleEnabled": false}"#, .stop),
            (#"{"autoplayEnabled": false, "loopEnabled": false, "shuffleEnabled": true}"#, .stop),
            (#"{"autoplayEnabled": true, "loopEnabled": true, "shuffleEnabled": true}"#, .loop),
            (#"{"autoplayEnabled": false, "whenVideoEnds": "shuffle"}"#, .shuffle),
        ] as [(String, AppSettings.VideoEndAction)])
    func endOfVideoSwitches(json: String, expected: AppSettings.VideoEndAction) throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.whenVideoEnds == expected)
    }

    // MARK: - Round-trip: encode then decode preserves all values

    @Test("Full encode/decode round-trip preserves all settings")
    func roundTripPreservesAllSettings() throws {
        var original = AppSettings()
        original.preferredQuality = .q1440
        original.playbackSpeed = 0.75
        original.whenVideoEnds = .shuffle
        original.controlsHideTimeout = 8
        original.hideShorts = true
        original.themeName = .dark
        original.historyState = .disabled
        original.sponsorBlockEnabled = false
        original.deArrowEnabled = true
        original.deArrowThumbnailsEnabled = true
        original.recordsYouTubeAnswers = true

        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: encoded)

        #expect(decoded.preferredQuality == original.preferredQuality)
        #expect(decoded.playbackSpeed == original.playbackSpeed)
        #expect(decoded.whenVideoEnds == original.whenVideoEnds)
        #expect(decoded.controlsHideTimeout == original.controlsHideTimeout)
        #expect(decoded.hideShorts == original.hideShorts)
        #expect(decoded.themeName == original.themeName)
        #expect(decoded.historyState == original.historyState)
        #expect(decoded.sponsorBlockEnabled == original.sponsorBlockEnabled)
        #expect(decoded.deArrowEnabled == original.deArrowEnabled)
        #expect(decoded.deArrowThumbnailsEnabled == original.deArrowThumbnailsEnabled)
        #expect(decoded.recordsYouTubeAnswers == original.recordsYouTubeAnswers)
    }

    // MARK: - Home rows

    @Test("Home rows saved with a row that no longer exists keep the rest of the choice")
    func removedHomeRowKeepsChoice() throws {
        let json = #"{"tvHomeRows": ["subscriptions", "becauseYouWatched"]}"#.data(using: .utf8)!
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(settings.tvHomeLayout.rows.filter(\.isOn).map(\.source.kind) == [.subscriptions, .shorts])
    }

    @Test("The Top Shelf's choice is saved; at first it has no rows turned off on Home before it existed")
    func topShelfPersists() throws {
        var settings = AppSettings()
        settings.tvHomeLayout.setOn(false, for: .builtIn(.subscriptions))
        settings.tvTopShelf.rows = ["subscriptions", "recommended"]
        settings.tvTopShelf.isMixed = true
        settings.tvTopShelf.setSpot(0, to: .builtIn(.subscriptions))
        let saved = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: saved) == settings)

        var older = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        older["tvTopShelf"] = nil
        let updated = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: older))
        #expect(updated.tvTopShelf.rows == ["continueWatching"])
        #expect(!updated.tvTopShelf.isMixed)
    }

    @Test("Home's layout and look are saved, and are the defaults in settings saved before they existed")
    func homeLayoutPersists() throws {
        var settings = AppSettings()
        settings.tvHomeLayout.add(.topic("Formula 1", order: .mostViewed))
        settings.tvHomeLayout.setOn(false, for: .builtIn(.playlists))
        settings.tvHomeSeeAll = .start
        settings.tvHomeGridColumns = 6
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved == settings)

        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(older.tvHomeLayout == HomeLayout())
        #expect(older.tvHomeSeeAll == .end)
        #expect(older.tvHomeGridColumns == 4)
    }

    @Test("A number of grid columns Settings doesn't offer falls back to four")
    func unknownGridColumns() throws {
        let json = Data(#"{"tvHomeGridColumns": 0}"#.utf8)
        #expect(try JSONDecoder().decode(AppSettings.self, from: json).tvHomeGridColumns == 4)
    }

    @Test("Turning the featured videos off is saved, and they are on in settings saved before that existed")
    func showFeaturedPersists() throws {
        var settings = AppSettings()
        settings.tvShowFeatured = false
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(!saved.tvShowFeatured)

        let older = Data(#"{"tvHomeRows": ["subscriptions"]}"#.utf8)
        #expect(try JSONDecoder().decode(AppSettings.self, from: older).tvShowFeatured)
    }

    @Test("The Recommended age filter is saved, and is off in settings saved before it existed")
    func recommendedAgePersists() throws {
        var settings = AppSettings()
        settings.tvRecommendedAge = .thirtyDays
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.tvRecommendedAge == .thirtyDays)
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(older.tvRecommendedAge == .anyTime)
    }

    @Test("The Live page's region is saved, and is the Apple TV's in settings saved before it existed")
    func liveRegionPersists() throws {
        var settings = AppSettings()
        settings.tvLiveRegion = "FR"
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.tvLiveRegion == "FR")
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).tvLiveRegion == nil)
    }

    @Test("SponsorBlock choices are saved, and one a newer release added doesn't reset the others")
    func sponsorBlockActionsSurviveUnknownCategory() throws {
        var settings = AppSettings()
        settings.sponsorBlockActions = [.sponsor: .nothing, .intro: .skip]
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.sponsorBlockActions == [.sponsor: .nothing, .intro: .skip])

        let json = Data(
            #"{"sponsorBlockActions": ["sponsor", "nothing", "newcategory", "skip", "intro", "mute"]}"#.utf8)
        let newer = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(newer.sponsorBlockActions == [.sponsor: .nothing])
    }

    // MARK: - Removed settings

    @Test("Settings saved with the removed Hide Watched Videos and Background Playback keys still decode")
    func removedKeysStillDecode() throws {
        let json = Data(
            """
            {"hideWatchedVideos": true, "hideWatchedThreshold": 0.75, "backgroundPlaybackEnabled": true,
             "playbackSpeed": 1.25, "blockedChannels": {"UC1": "Channel One"}}
            """.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(settings.playbackSpeed == 1.25)
        #expect(settings.blockedChannels == ["UC1": "Channel One"])
        let encoded = try #require(String(data: JSONEncoder().encode(settings), encoding: .utf8))
        #expect(!encoded.contains("hideWatched"))
        #expect(!encoded.contains("backgroundPlayback"))
    }

    @Test(
        "Whoever had chosen H.264, which ended at 1080p, keeps that as the quality",
        arguments: [
            (#"{"tvVideoCodec": "h264"}"#, AppSettings.VideoQuality.q1080),
            (#"{"tvVideoCodec": "h264", "preferredQuality": "2160p"}"#, .q1080),
            (#"{"tvVideoCodec": "h264", "preferredQuality": "720p"}"#, .q720),
            (#"{"preferH264": true}"#, .q1080),
            (#"{"preferH264": true, "tvVideoCodec": "av1"}"#, .auto),
            (#"{"tvVideoCodec": "vp9Only"}"#, .auto),
            (#"{"tvVideoCodec": "av1", "preferredQuality": "1440p"}"#, .q1440),
        ])
    func removedCodecChoice(json: String, quality: AppSettings.VideoQuality) throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.preferredQuality == quality)
        let encoded = try #require(String(data: JSONEncoder().encode(settings), encoding: .utf8))
        #expect(!encoded.contains("tvVideoCodec"))
    }

    @Test("Settings saved with the removed sections, H.264 and schema-version keys still decode")
    func removedSectionsCodecAndVersionKeysStillDecode() throws {
        let json = Data(
            """
            {"enabledSections": ["home"], "preferH264": true, "settingsVersion": 1, "playbackSpeed": 1.5}
            """.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(settings.playbackSpeed == 1.5)
        let encoded = try #require(String(data: JSONEncoder().encode(settings), encoding: .utf8))
        #expect(!encoded.contains("enabledSections"))
        #expect(!encoded.contains("preferH264"))
        #expect(!encoded.contains("settingsVersion"))
    }

    @Test("Settings saved with the removed proof-of-origin token server URL still decode")
    func removedTokenServerURLStillDecodes() throws {
        let json = Data(
            """
            {"poTokenServiceURL": "https://example.com/token", "playbackSpeed": 1.5}
            """.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(settings.playbackSpeed == 1.5)
        let encoded = try #require(String(data: JSONEncoder().encode(settings), encoding: .utf8))
        #expect(!encoded.contains("poToken"))
    }

    // MARK: - Completely empty JSON → all defaults (no crash)

    /// Simulates a completely empty JSON object (e.g. corrupted store).
    /// Must return all defaults rather than throwing or crashing.
    @Test("Completely empty JSON decodes to all defaults without crashing")
    func emptyJSONDecodesToDefaults() throws {
        let json = "{}".data(using: .utf8)!
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        let defaults = AppSettings()

        #expect(settings.preferredQuality == defaults.preferredQuality)
        #expect(settings.playbackSpeed == defaults.playbackSpeed)
        #expect(settings.whenVideoEnds == defaults.whenVideoEnds)
        #expect(settings.sponsorBlockEnabled == defaults.sponsorBlockEnabled)
    }
}
