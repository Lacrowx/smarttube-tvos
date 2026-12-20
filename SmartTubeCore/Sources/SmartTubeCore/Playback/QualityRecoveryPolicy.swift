import Foundation

// MARK: - Quality Recovery Policy
//
// Pure classification of a failed quality-switch reload; error domains are string constants, so no
// AVFoundation import.

// Known error domain strings. Using literals avoids importing AVFoundation into this
// Foundation-only core module. Values match the frameworks' public constants.
private let nsURLErrorDomain = NSURLErrorDomain
private let avFoundationErrorDomain = "AVFoundationErrorDomain"

/// Describes what recovery action `PlaybackQualityManager` should take when an
/// `AVPlayerItem` enters the `.failed` state during a quality-switch reload.
public enum QualityRecoveryAction: Sendable {
    /// HTTP 403 — invalidate the player-info cache and re-fetch via the 403 recovery path.
    case retry403Recovery
    /// A specific quality cap failed — revert `selectedFormat` to Auto and reload the master.
    case revertToAuto
    /// Auto HLS produced an H.264 decode error on first attempt — reload with a bitrate cap.
    case retryWithH264Cap
    /// Unrecoverable; surface the error to the user.
    case fail(error: Error?)
}

/// Priority: 403, then non-auto quality, then H.264 decode error on the first attempt, else fail.
public func qualityRecoveryAction(
    for error: NSError,
    quality: AppSettings.VideoQuality,
    hasAppliedH264Cap: Bool
) -> QualityRecoveryAction {
    let is403 = error.domain == nsURLErrorDomain && error.code == -1102
    let isH264DecodeError = error.domain == avFoundationErrorDomain && error.code == -11833
    if is403 { return .retry403Recovery }
    if quality != .auto { return .revertToAuto }
    if !hasAppliedH264Cap && isH264DecodeError { return .retryWithH264Cap }
    return .fail(error: error)
}
