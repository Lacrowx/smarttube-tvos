import AVFoundation
import Foundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

/// The alternate audio renditions of an HLS item: the tracks to pick from, and the option that
/// plays each one.
struct AudioRenditions {
    private(set) var tracks: [AudioTrack] = []
    private(set) var options: [String: AVMediaSelectionOption] = [:]

    init(in group: AVMediaSelectionGroup) {
        let mainContentOptions = group.options.filter {
            $0.hasMediaCharacteristic(.isMainProgramContent)
        }
        // Phase 1 is only useful when it discriminates: some (but not all) options
        // carry the characteristic. YouTube sometimes sets isMainProgramContent on
        // EVERY dubbed track, causing all to appear as "Original". In that case we
        // fall through to Phase 2 (HLS DEFAULT=YES identity check).
        let phase1Discriminates =
            !mainContentOptions.isEmpty
            && mainContentOptions.count < group.options.count

        let defaultLocale =
            group.defaultOption?.locale?.identifier
            ?? group.defaultOption?.extendedLanguageTag
            ?? (group.defaultOption != nil ? "present/no-locale" : "nil")
        // Verify defaultOption identity: it must be one of the options in group.options.
        // If not, the === comparison will always return false and phase-2 will silently fail.
        let defaultFoundInOptions =
            group.defaultOption.map { def in
                group.options.contains { $0 === def }
            } ?? true  // nil defaultOption is fine (phase-2 simply marks none as original)
        playerLog.notice(
            "AudioTrackManager: \(group.options.count) option(s), phase1Discriminates=\(phase1Discriminates) (mainContent=\(mainContentOptions.count)) defaultOption=\(defaultLocale) defaultInOptions=\(defaultFoundInOptions)"
        )

        for option in group.options {
            let locale =
                option.locale?.identifier
                ?? option.extendedLanguageTag
                ?? "unknown"
            let displayName = languageName(of: option) ?? locale
            let isMainContent = option.hasMediaCharacteristic(.isMainProgramContent)
            let isAuxiliary = option.hasMediaCharacteristic(.isAuxiliaryContent)
            let isDefault = Self.isDefault(option, in: group)
            let isOriginal: Bool = phase1Discriminates ? isMainContent : isDefault
            playerLog.notice(
                "  AudioOption: locale=\(locale) isMainContent=\(isMainContent) isAuxiliary=\(isAuxiliary) isDefault=\(isDefault) isOriginal=\(isOriginal) displayName=\(displayName)"
            )
            let isAudioDescription =
                option.hasMediaCharacteristic(.describesVideoForAccessibility)
                || option.displayName.localizedCaseInsensitiveContains("descriptive")
            // An audio description track usually shares its locale with the original, so it
            // gets its own ID to keep both selectable.
            let trackID = isAudioDescription ? "\(locale).audio-description" : locale
            let track = AudioTrack(
                id: trackID,
                name: isAudioDescription ? AudioTrack.audioDescriptionName(for: displayName) : displayName,
                languageCode: locale, isOriginal: isOriginal,
                isAudioDescription: isAudioDescription)
            tracks.append(track)
            options[trackID] = option
        }
        markOriginalIfMissing()
    }

    /// Phase 2: HLS DEFAULT=YES. Use locale/tag equality as fallback to ===
    /// because some AVFoundation versions return a different instance for defaultOption.
    private static func isDefault(_ option: AVMediaSelectionOption, in group: AVMediaSelectionGroup) -> Bool {
        group.defaultOption.map { def in
            def === option
                || (def.locale != nil && def.locale == option.locale)
                || (def.extendedLanguageTag != nil && def.extendedLanguageTag == option.extendedLanguageTag)
        } ?? false
    }

    /// The name of the option's language in the device's language.
    private func languageName(of option: AVMediaSelectionOption) -> String? {
        option.locale.flatMap { loc -> String? in
            let name = Locale.current.localizedString(forLanguageCode: loc.identifier)
            if let name, !name.isEmpty { return name }
            // Fall back to English locale when the device locale cannot resolve the code.
            return Locale(identifier: "en_US").localizedString(forLanguageCode: loc.identifier)
        }
    }

    private mutating func markOriginalIfMissing() {
        var originalCount = tracks.filter(\.isOriginal).count
        playerLog.notice(
            "AudioTrackManager: \(originalCount)/\(tracks.count) track(s) marked isOriginal=true after phase1/2")

        // Phase 3: when phase 1 and 2 both miss (YouTube sometimes omits DEFAULT=YES
        // and doesn't set isMainProgramContent distinctly), fall back to isAuxiliaryContent.
        // Dubbed tracks carry this characteristic; the creator's original does not.
        if originalCount == 0, tracks.count > 1 {
            let nonAuxiliaryLocales = options.filter { _, opt in
                !opt.hasMediaCharacteristic(.isAuxiliaryContent)
                    && !opt.hasMediaCharacteristic(.describesVideoForAccessibility)
            }.map(\.key)
            playerLog.notice(
                "AudioTrackManager: Phase 3 — \(nonAuxiliaryLocales.count) non-auxiliary track(s): \(nonAuxiliaryLocales.joined(separator: ", "))"
            )
            if nonAuxiliaryLocales.count == 1, let locale = nonAuxiliaryLocales.first {
                tracks = tracks.map { $0.withOriginal($0.id == locale) }
                originalCount = 1
                playerLog.notice("AudioTrackManager: Phase 3 — marked \(locale) as original")
            }
        }

        // Phase 4: last resort — YouTube consistently appends the creator's original
        // audio LAST in the HLS manifest when other tracks are AI dubs. Confirmed in
        // logs: all 13 tracks had isMainProgramContent=true, defaultOption=nil, and
        // the original English (en-US) was the final option.
        if originalCount == 0, let lastTrack = tracks.last(where: { !$0.isAudioDescription }) {
            playerLog.notice(
                "AudioTrackManager: Phase 4 — marking last track (\(lastTrack.id)) as original (YouTube puts creator audio last)"
            )
            tracks = tracks.map { $0.withOriginal($0.id == lastTrack.id) }
            originalCount = 1
        }

        playerLog.notice("AudioTrackManager: final \(originalCount)/\(tracks.count) isOriginal=true")
    }
}
