import Foundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

/// Logs the error a load shows, unless it is an expected one.
@MainActor
func logPlayerError(_ error: any Error, of load: PlaybackSession) {
    let nsError = error as NSError
    // Transient connectivity errors are expected in poor-network conditions and are
    // not actionable. Logging them as errors flooded the log — skip them.
    //   -1    = unknown (generic network failure, same signal as below)
    //   -999  = request cancelled (AVPlayer or URLSession cancelled in-flight
    //           request — user navigated away or a superseded task was cancelled)
    //   -1001 = request timed out (slow server or poor connectivity)
    //   -1005 = network connection lost
    //   -1009 = device offline
    //   -1202 = invalid/untrusted certificate (SSL inspection proxy, user-side issue)
    let transientCodes = [-1, -999, -1001, -1005, -1009, -1202]
    guard !(nsError.domain == NSURLErrorDomain && transientCodes.contains(nsError.code)) else {
        return
    }
    // APIError.unavailable means YouTube's server returned a known-unplayable status
    // (bot-detection, rate-limit, private/members-only, region block, cipher-protected
    // URLs). These are never app bugs — don't log them as player errors.
    // Pattern-match directly on the type rather than relying on NSError.code
    // (which shifts when enum cases are reordered).
    // APIError.ipBlocked is logged in the loading path — skip double-logging here.
    if let apiError = error as? APIError {
        if case .unavailable = apiError { return }
        if case .ipBlocked = apiError { return }
    }
    playerLog.logError(
        error,
        context: [
            "video_id": load.video.id,
            "video_title": load.video.title,
            "stream_url": load.playingStreamURL?.logDescription ?? "none",
            "error_message": error.localizedDescription,
            "error_domain": nsError.domain,
            "error_code": "\(nsError.code)",
            "retry_attempts": "\(load.retryAttempts)",
            "current_time": "\(Int(load.currentTime))s",
        ])
}
