import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - AudioTrackDelegate

@MainActor
protocol AudioTrackDelegate: AnyObject {
    var settings: AppSettings { get set }
}

// MARK: - AudioTrackManager

/// Owns the audio track state of the current item.
@MainActor
@Observable
final class AudioTrackManager {

    // MARK: - State

    var availableAudioTracks: [AudioTrack] = []
    var selectedAudioTrack: AudioTrack?

    // AVMediaSelectionGroup is not Sendable — keep nonisolated(unsafe) on MainActor class
    @ObservationIgnored nonisolated(unsafe) var audioSelectionGroup: AVMediaSelectionGroup?
    @ObservationIgnored var audioOptionsByID: [String: AVMediaSelectionOption] = [:]
    /// Finds the tracks of the current item and picks one.
    @ObservationIgnored private(set) var tracksTask: Task<Void, Never>?

    /// Called when the user selects a language track via the YT-EXT-AUDIO-CONTENT-ID path
    /// (YouTube HLS with per-language variant streams, not #EXT-X-MEDIA groups).
    /// The closure triggers an AVPlayerItem reload for the selected language.
    @ObservationIgnored var onHLSLanguageChange: ((AudioTrack?) -> Void)?

    // MARK: - Dependencies

    @ObservationIgnored weak var delegate: (any AudioTrackDelegate)?
    let player: AVPlayer

    // MARK: - Init

    init(player: AVPlayer) {
        self.player = player
    }

    // MARK: - Interface

    /// Switches to `track`, or resets to the HLS default when `nil`.
    /// Applies to the current video only: every video starts in the language from Settings.
    /// For the YT-EXT-AUDIO-CONTENT-ID HLS path (no audioSelectionGroup), fires
    /// onHLSLanguageChange so the caller can reload the AVPlayerItem with the right language.
    func selectAudioTrack(_ track: AudioTrack?) {
        selectedAudioTrack = track
        if let group = audioSelectionGroup {
            guard let item = player.currentItem else { return }
            if let track, let option = audioOptionsByID[track.id] {
                item.select(option, in: group)
            } else {
                item.selectMediaOptionAutomatically(in: group)
            }
        } else if let onChange = onHLSLanguageChange {
            onChange(track)
        }
        playerLog.notice("Audio → \(track?.name ?? "Auto (preference cleared)")")
    }

    /// Loads alternate audio renditions from the HLS manifest of `item` and auto-applies
    /// the user's saved language preference.
    func loadAudioTracks(from item: AVPlayerItem) {
        tracksTask = Task { [weak self] in
            guard let self else { return }
            let asset = item.asset
            // A single-track variant manifest still needs its track applied: !isEmpty, not count > 1.
            let group = try? await asset.loadMediaSelectionGroup(for: .audible)
            let groupDesc = group.map { "\($0.options.count) option(s)" } ?? "nil"
            playerLog.notice("AudioTrackManager: loadMediaSelectionGroup=\(groupDesc)")
            guard let group, !group.options.isEmpty, item === self.player.currentItem else { return }
            self.apply(AudioRenditions(in: group), in: group, to: item)
        }
    }

    private func apply(_ renditions: AudioRenditions, in group: AVMediaSelectionGroup, to item: AVPlayerItem) {
        let tracks = renditions.tracks
        audioSelectionGroup = group
        audioOptionsByID = renditions.options

        // Variant playlists have fewer renditions: keep the track list so the picker stays visible.
        if !availableAudioTracks.isEmpty, tracks.count < availableAudioTracks.count {
            let selectedID = selectedAudioTrack?.id
            if let selectedID, let option = renditions.options[selectedID] {
                item.select(option, in: group)
            } else if let defaultOption = group.defaultOption {
                item.select(defaultOption, in: group)
            }
            playerLog.notice(
                "Quality variant: \(tracks.count) audio rendition(s) vs \(availableAudioTracks.count) known — preserved track list, re-applied selection"
            )
            return
        }

        availableAudioTracks = tracks

        let autoSelect = self.autoSelect(from: tracks)
        selectedAudioTrack = autoSelect
        if let autoSelect, let option = renditions.options[autoSelect.id] {
            item.select(option, in: group)
        }
        playerLog.notice(
            "Audio tracks: \(tracks.map(\.name).joined(separator: ", ")) — auto-selected: \(autoSelect?.name ?? "default")"
        )
    }

    /// The track picked earlier for this video when the new item has it too (a quality switch or
    /// a reload), else the automatic pick.
    private func autoSelect(from tracks: [AudioTrack]) -> AudioTrack? {
        if let picked = selectedAudioTrack, let match = tracks.first(where: { $0.id == picked.id }) { return match }
        return AudioTrack.autoSelect(from: tracks, preferredLanguage: delegate?.settings.preferredAudioLanguage)
    }
}
