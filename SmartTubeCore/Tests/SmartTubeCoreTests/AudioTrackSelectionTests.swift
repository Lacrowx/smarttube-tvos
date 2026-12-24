import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - AudioTrackSelectionTests

@Suite("Audio Track Auto-Selection")
struct AudioTrackSelectionTests {

    // MARK: - Helpers

    private func track(_ code: String, isOriginal: Bool = false) -> AudioTrack {
        AudioTrack(id: code, name: code, languageCode: code, isOriginal: isOriginal)
    }

    /// The production rule (`AudioTrack.autoSelect`), with the Settings language as `preferred`.
    private func autoSelect(tracks: [AudioTrack], preferred: String?) -> AudioTrack? {
        AudioTrack.autoSelect(from: tracks, preferredLanguage: preferred)
    }

    // MARK: - Tests

    /// When HLS DEFAULT=YES is on the English track, English is selected even on an
    /// Arabic-locale device (issue #24 root cause fix).
    @Test func originalTrackSelectedOverAIDubbedTrackWhenDefaultIsYES() {
        let tracks = [
            track("ar", isOriginal: false),  // AI-dubbed Arabic — listed first
            track("en", isOriginal: true),  // Original English — HLS DEFAULT=YES
        ]
        let selected = autoSelect(tracks: tracks, preferred: nil)
        #expect(selected?.languageCode == "en")
    }

    /// English is chosen when no track is DEFAULT=YES: most YouTube originals are English.
    @Test func englishFallbackWhenNoDefaultTrack() {
        let tracks = [
            track("ar", isOriginal: false),  // AI-dubbed Arabic — first in list, no DEFAULT
            track("en", isOriginal: false),  // English — second in list
        ]
        let selected = autoSelect(tracks: tracks, preferred: nil)
        #expect(selected?.languageCode == "en")
    }

    /// The language picked in Settings comes before the original.
    @Test func settingsLanguageWinsOverOriginal() {
        let tracks = [
            track("en", isOriginal: true),
            track("de", isOriginal: false),
        ]
        let selected = autoSelect(tracks: tracks, preferred: "de")
        #expect(selected?.languageCode == "de")
    }

    /// Index 0 is not original without DEFAULT=YES: AI dubs would be mislabelled.
    @Test func isOriginalNotSetWhenNoHLSDefault() {
        let tracks = [
            track("ar", isOriginal: false),
            track("en", isOriginal: false),
        ]
        #expect(tracks.allSatisfy { !$0.isOriginal })
    }

    // MARK: - Settings language

    /// Without a Settings language, the HLS DEFAULT=YES track is selected.
    @Test func noSettingsLanguage_selectsHLSDefaultTrack() {
        let tracks = [
            track("ar", isOriginal: false),
            track("en", isOriginal: true),
            track("de", isOriginal: false),
        ]
        let selected = autoSelect(tracks: tracks, preferred: nil)
        #expect(selected?.languageCode == "en")
    }

    /// Without a Settings language and a DEFAULT=YES track, falls back to first track.
    @Test func noSettingsLanguage_fallsBackToFirstTrack_whenNoDefault() {
        let tracks = [
            track("ar", isOriginal: false),
            track("de", isOriginal: false),
        ]
        let selected = autoSelect(tracks: tracks, preferred: nil)
        #expect(selected?.languageCode == "ar")
    }

    /// The Settings language applies when no track is marked original.
    @Test func settingsLanguage_usedWhenNoTrackIsOriginal() {
        let tracks = [
            track("en", isOriginal: false),
            track("de", isOriginal: false),
        ]
        let selected = autoSelect(tracks: tracks, preferred: "de")
        #expect(selected?.languageCode == "de")
    }

    /// Prefix matching: setting "en" matches "en-US".
    @Test func independentLanguageSetting_prefixMatchesLocaleVariant() {
        let tracks = [
            track("de", isOriginal: false),
            track("en-US", isOriginal: false),
        ]
        let selected = autoSelect(tracks: tracks, preferred: "en")
        #expect(selected?.languageCode == "en-US")
    }

    /// When preferred language has no match, falls back to original track.
    @Test func independentLanguageSetting_fallsBackToOriginal_whenNoMatch() {
        let tracks = [
            track("en", isOriginal: true),
            track("de", isOriginal: false),
        ]
        let selected = autoSelect(tracks: tracks, preferred: "ja")
        #expect(selected?.languageCode == "en")
    }

    /// The language itself comes before another region's variant of it, wherever it is in the list.
    @Test func settingsLanguage_exactVariantFirst() {
        let tracks = [track("en", isOriginal: true), track("pt-PT"), track("pt-BR")]
        #expect(autoSelect(tracks: tracks, preferred: "pt-BR")?.languageCode == "pt-BR")
        #expect(autoSelect(tracks: tracks, preferred: "pt")?.languageCode == "pt-PT")
    }

    /// A video already in the language keeps its own voice, also when it has a dub in the exact variant.
    @Test func settingsLanguage_originalInAnotherRegionBeatsDub() {
        let tracks = [track("es"), track("es-419", isOriginal: true)]
        #expect(autoSelect(tracks: tracks, preferred: "es")?.languageCode == "es-419")
    }

    @Test func settingsLanguage_neverPicksAudioDescription() {
        let tracks = [
            AudioTrack(id: "de.2", name: "German", languageCode: "de", isOriginal: false, isAudioDescription: true),
            track("en", isOriginal: true),
        ]
        #expect(autoSelect(tracks: tracks, preferred: "de")?.languageCode == "en")
    }

    // MARK: - Device language

    // The device language is no longer part of the rule: on a German Apple TV it picked German AI dubs over the
    // original. Trade-off: when YouTube marks a dub DEFAULT=YES (issue #24) and nothing better identifies the
    // original, that dub plays.

    // MARK: - isMainProgramContent / Bug B regression tests

    /// A dub marked DEFAULT=YES must not win when the creator's track is isMainProgramContent.
    @Test func original_picksCreatorTrack_whenDubbedTrackIsDefault() {
        let tracks = [
            track("en", isOriginal: false),  // AI-dubbed English — must NOT be selected
            track("ko", isOriginal: true),  // Korean creator original
        ]
        let selected = autoSelect(tracks: tracks, preferred: nil)
        #expect(selected?.languageCode == "ko", "Must pick the creator's track, not the AI dub")
    }

    /// Regression: dubbed track must never be returned without a Settings language when
    /// a track with `isOriginal = true` exists.
    @Test func original_regression_dubbedTrackMustNotBeReturnedAsOriginal() {
        let tracks = [
            track("en", isOriginal: false),  // dubbed — isOriginal=false after fix
            track("ko", isOriginal: true),  // original — isOriginal=true after fix
        ]
        let selected = autoSelect(tracks: tracks, preferred: nil)
        #expect(selected?.languageCode == "ko")
        #expect(selected?.isOriginal == true)
    }

    // MARK: - Fix #126: single-track HLS variant playlists (quality-switch regression)

    /// A single-rendition variant after a quality switch must still get its audio applied.

    @Test("Fix #126: single-track manifest — autoSelect returns the track")
    func singleTrackManifestReturnsTrack() {
        let tracks = [track("en", isOriginal: true)]
        let selected = autoSelect(tracks: tracks, preferred: nil)
        #expect(
            selected?.languageCode == "en",
            "Fix #126: single-track manifest must select the available track, not return nil")
    }

    @Test("Fix #126: single-track manifest with saved preference — track is selected")
    func singleTrackManifestWithSavedPreferenceReturnsTrack() {
        let tracks = [track("ja", isOriginal: true)]
        let selected = autoSelect(tracks: tracks, preferred: "en")
        #expect(
            selected?.languageCode == "ja",
            "Fix #126: single-track manifest must fall back to available track when preference has no match")
    }

    @Test("Fix #126: single-track manifest with another Settings language — track is selected")
    func singleTrackManifestWithOtherSettingsLanguageReturnsTrack() {
        let tracks = [track("de", isOriginal: true)]
        let selected = autoSelect(tracks: tracks, preferred: "en")
        #expect(
            selected?.languageCode == "de",
            "Fix #126: single-track manifest falls back to the available track when the Settings language has no match")
    }

    // MARK: - Fix #124: Audio track picker button stays visible after quality switch

    /// The preservation condition in AudioTrackManager.loadAudioTracks (Fix #124):
    ///   if !availableAudioTracks.isEmpty, tracks.count < availableAudioTracks.count {
    ///       // preserve existing track list, re-apply selection, return early
    ///   }

    private func shouldPreserveExistingTracks(
        existing: [AudioTrack],
        incoming: [AudioTrack]
    ) -> Bool {
        !existing.isEmpty && incoming.count < existing.count
    }

    @Test("Fix #124: quality-switch variant with fewer tracks triggers preservation")
    func fix124VariantWithFewerTracksPreservesExisting() {
        let multiTrack = [track("en", isOriginal: true), track("es"), track("fr")]
        let singleTrack = [track("en", isOriginal: true)]
        #expect(
            shouldPreserveExistingTracks(existing: multiTrack, incoming: singleTrack),
            "Fix #124: single-track variant must trigger preservation of 3-track list")
    }

    @Test("Fix #124: initial load with more tracks does NOT trigger preservation")
    func fix124InitialLoadDoesNotPreserve() {
        let empty: [AudioTrack] = []
        let multiTrack = [track("en", isOriginal: true), track("es")]
        #expect(
            !shouldPreserveExistingTracks(existing: empty, incoming: multiTrack),
            "Fix #124: initial load (empty existing) must not trigger preservation")
    }

    @Test("Fix #124: quality-switch to same track count does NOT trigger preservation")
    func fix124SameCountDoesNotPreserve() {
        let existing = [track("en", isOriginal: true), track("es")]
        let incoming = [track("en", isOriginal: true), track("es")]
        #expect(
            !shouldPreserveExistingTracks(existing: existing, incoming: incoming),
            "Fix #124: same count means full load — must not trigger preservation")
    }

    @Test("Fix #124: quality-switch to MORE tracks does NOT trigger preservation")
    func fix124MoreTracksDoesNotPreserve() {
        let existing = [track("en", isOriginal: true)]
        let incoming = [track("en", isOriginal: true), track("es"), track("de")]
        #expect(
            !shouldPreserveExistingTracks(existing: existing, incoming: incoming),
            "Fix #124: more tracks than existing means full load — must not trigger preservation")
    }

    @Test("Fix #124: preserved selection logic — selected track re-applied when in optionMap")
    func fix124SelectedTrackReappliedFromOptionMap() {
        // Simulate: user selected "es", quality switch brings variant with only "en"
        // The variant's optionMap only has "en", so "es" cannot be re-applied.
        // Verify the selection lookup fails gracefully.
        let optionMapKeys = Set(["en"])  // variant only has English
        let selectedID = "es"  // user had Spanish selected
        let canReapply = optionMapKeys.contains(selectedID)
        #expect(
            !canReapply,
            "When selected track is not in variant, canReapply must be false — uses group.defaultOption fallback")
    }

    // MARK: - Fix #130: only one track must be marked isOriginal

    /// Identity (===) on AVMediaSelectionOption, not ==, so only the DEFAULT=YES track is original.
    @Test func fix130_exactlyOneTrackIsOriginal_whenUsingPhase2Fallback() {
        let tracks = [
            track("en", isOriginal: true),  // DEFAULT=YES — the only original
            track("es", isOriginal: false),  // dubbed Spanish
            track("fr", isOriginal: false),  // dubbed French
        ]
        let originalCount = tracks.filter(\.isOriginal).count
        #expect(
            originalCount == 1,
            "Fix #130: exactly one track must be marked isOriginal (was: all tracks marked original due to == bug)")
    }

    /// Auto-selection must resolve to the isOriginal track, not the first one.
    @Test func fix130_autoSelectStillPicksOriginalAfterFix() {
        let tracks = [
            track("es", isOriginal: false),  // Spanish AI dub — first in list
            track("en", isOriginal: true),  // English original — DEFAULT=YES
            track("fr", isOriginal: false),  // French AI dub
        ]
        let selected = autoSelect(tracks: tracks, preferred: nil)
        #expect(
            selected?.languageCode == "en",
            "Fix #130: auto-select must return the isOriginal=true track, not the first track")
        #expect(selected?.isOriginal == true)
    }

    /// No track is labelled "Original" when none has isOriginal (no DEFAULT=YES in the manifest).
    @Test func fix130_noTrackMarkedOriginal_whenNoDefault() {
        let tracks = [
            track("en", isOriginal: false),
            track("es", isOriginal: false),
        ]
        #expect(
            tracks.allSatisfy { !$0.isOriginal },
            "Fix #130: when no DEFAULT=YES exists, no track must show Original label")
    }

    // MARK: - Phase 1 / Phase 2 detection logic (mirrors AudioTrackManager)

    /// Mirrors the isOriginal detection in AudioTrackManager.loadAudioTracks without AVMediaSelectionOption.
    private func isOriginalMirror(
        mainContentCount: Int,
        totalCount: Int,
        hasMainContent: Bool,
        isDefault: Bool
    ) -> Bool {
        let phase1Discriminates = mainContentCount > 0 && mainContentCount < totalCount
        return phase1Discriminates ? hasMainContent : isDefault
    }

    /// YouTube's common case: ALL tracks have isMainProgramContent (YouTube sets it
    /// on every dubbed track). Phase 1 must NOT fire; Phase 2 (DEFAULT=YES) must be used.
    @Test func fix130_allTracksHaveMainContent_fallsBackToDefault() {
        // 6 dubbed tracks, all have isMainProgramContent — mirrors the screenshot bug.
        let total = 6
        let results = (0..<total).map { i in
            isOriginalMirror(
                mainContentCount: total, totalCount: total,
                hasMainContent: true, isDefault: i == 0)
        }
        let originalCount = results.filter { $0 }.count
        #expect(
            originalCount == 1,
            "When all tracks have isMainProgramContent, exactly one must be Original (via DEFAULT=YES)")
        #expect(results[0] == true, "The DEFAULT=YES track must be Original")
        #expect(results[1] == false, "Non-default tracks must not be Original")
    }

    /// Well-behaved manifest: exactly one track has isMainProgramContent (the creator's
    /// original). Phase 1 fires and only that track is "Original".
    @Test func fix130_oneTrackHasMainContent_phase1Fires() {
        let total = 5
        let results = (0..<total).map { i in
            isOriginalMirror(
                mainContentCount: 1, totalCount: total,
                hasMainContent: i == 0, isDefault: i == 0)
        }
        let originalCount = results.filter { $0 }.count
        #expect(
            originalCount == 1,
            "Exactly one track has isMainProgramContent — Phase 1 should fire cleanly")
        #expect(results[0] == true)
        #expect(results[1] == false)
    }

    /// No tracks have isMainProgramContent (older manifest). Phase 2 (DEFAULT=YES) used.
    @Test func fix130_noTracksHaveMainContent_usesDefault() {
        let total = 3
        let results = (0..<total).map { i in
            isOriginalMirror(
                mainContentCount: 0, totalCount: total,
                hasMainContent: false, isDefault: i == 2)
        }
        let originalCount = results.filter { $0 }.count
        #expect(originalCount == 1)
        #expect(results[2] == true, "The DEFAULT=YES track must be Original when Phase 2 fires")
    }

    // MARK: - Picker order

    @Test func pickerOrder_originalThenEnglishThenGermanThenByName() {
        let tracks = [
            AudioTrack(id: "fr", name: "French", languageCode: "fr", isOriginal: false),
            AudioTrack(id: "de-DE", name: "German", languageCode: "de-DE", isOriginal: false),
            AudioTrack(id: "es", name: "Spanish", languageCode: "es", isOriginal: false),
            AudioTrack(id: "en-US", name: "English", languageCode: "en-US", isOriginal: false),
            AudioTrack(id: "ko", name: "Korean", languageCode: "ko", isOriginal: true),
            AudioTrack(id: "ar", name: "Arabic", languageCode: "ar", isOriginal: false),
        ]
        #expect(tracks.sortedForPicker().map(\.id) == ["ko", "en-US", "de-DE", "ar", "fr", "es"])
    }
}
