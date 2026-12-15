import Foundation

// MARK: - Duration formatting
//
// Single source of truth for H:MM:SS / M:SS formatting.

/// Formats a `TimeInterval` as `H:MM:SS` (hours present) or `M:SS`.
/// Negative values are clamped to zero; NaN and infinity format as zero too, and huge values
/// are capped, since `Int(_:)` traps on all of them.
public func formatDuration(_ t: TimeInterval) -> String {
    let total = t.isFinite ? Int(min(max(t, 0), 1_000_000_000)) : 0
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return String(format: "%d:%02d", m, s)
}
