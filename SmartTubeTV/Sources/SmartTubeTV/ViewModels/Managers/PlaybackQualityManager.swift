import Foundation
import Observation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

/// A load's quality: the menu, the pick, and the change under way. `PlaybackViewModel+QualitySwitch`
/// plays what is picked.
@MainActor
@Observable
final class PlaybackQualityManager {
    var selectedFormat: VideoFormat?
    /// The quality label most recently chosen by the user (e.g. "720p60").
    /// Unlike `selectedFormat`, this is NOT cleared when a CDN/composition failure
    /// reverts `selectedFormat` to nil. It reflects user *intent*, used by the
    /// Stats for Nerds "Selected" row and by UI tests that verify selectFormat was called.
    /// Cleared only when the user picks Auto.
    var pendingQualityLabel: String = ""
    /// The user's quality pick for the *current video*, set by `pick`.
    /// `nil` = no pick this video (the persisted default applies); `.auto` = the
    /// user explicitly chose Auto for this video. Unlike `selectedFormat`, this
    /// survives CDN-failure reverts.
    private(set) var perVideoQuality: AppSettings.VideoQuality?
    var availableFormats: [VideoFormat] = []
    var hlsVariantURLs: [Int: URL] = [:]
    var hasAppliedH264Cap: Bool = false
    /// Builds the files of a picked quality.
    @ObservationIgnored var qualityTask: Task<Void, Never>?

    /// Ends the change under way.
    func cancel() {
        qualityTask?.cancel()
        qualityTask = nil
        hasAppliedH264Cap = false
    }

    /// Notes the user's pick (nil for Auto) and returns its quality tier. Ends an earlier change.
    func pick(_ format: VideoFormat?) -> AppSettings.VideoQuality {
        qualityTask?.cancel()
        qualityTask = nil
        selectedFormat = format
        pendingQualityLabel = format?.qualityLabel ?? ""
        let quality = format.map(Self.tier) ?? .auto
        perVideoQuality = quality
        return quality
    }

    private static func tier(of format: VideoFormat) -> AppSettings.VideoQuality {
        // 4320p and 2880p entries have no tier of their own: they count as the highest one.
        let height = min(format.nominalHeight, AppSettings.VideoQuality.q2160.maxHeight ?? format.nominalHeight)
        guard let tier = AppSettings.VideoQuality.from(height: height) else {
            playerLog.error("no quality tier for a height of \(format.height)p — falling back to Auto")
            assertionFailure("format with non-standard height \(format.height) not in VideoQuality enum")
            return .auto
        }
        return tier
    }

    /// The quality cap recovery and stream-selection paths must honour: the pick for this video when
    /// there is one, else the persisted `preferred` one.
    func effectiveQuality(preferred: AppSettings.VideoQuality) -> AppSettings.VideoQuality {
        perVideoQuality ?? preferred
    }

    /// Has the menu show the format that plays in the effective quality, for a stream whose item
    /// was capped to it already.
    func selectEffectiveFormat(preferred: AppSettings.VideoQuality) {
        selectedFormat = effectiveQuality(preferred: preferred).maxHeight.flatMap { maximum in
            availableFormats.first { $0.height <= maximum }
        }
    }
}
