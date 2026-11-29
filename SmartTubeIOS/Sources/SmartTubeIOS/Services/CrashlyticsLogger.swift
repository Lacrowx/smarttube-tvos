import Foundation
import SmartTubeIOSCore
import os

/// Logs to `os.Logger` only. The app sends no crash reports or analytics; the name is kept
/// from the time this forwarded breadcrumbs to Firebase Crashlytics. The report helpers
/// below write their findings to the device log, where `log collect` picks them up.
public struct CrashlyticsLogger: Sendable {

    /// Short identifier (8 hex chars) generated once per app session, shown in the
    /// Stats for Nerds debug overlay as a local reference number.
    static let sessionReportID: String = {
        let raw = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        return String(raw.prefix(8)).uppercased()
    }()
    private static let reportLog = Logger(subsystem: appSubsystem, category: "Report")
    private let logger: Logger
    private let category: String

    init(subsystem: String = appSubsystem, category: String) {
        logger = Logger(subsystem: subsystem, category: category)
        self.category = category
    }

    func notice(_ message: @autoclosure () -> String) {
        let msg = message()
        logger.notice("\(msg, privacy: .public)")
    }

    func error(_ message: @autoclosure () -> String) {
        let msg = message()
        logger.error("\(msg, privacy: .public)")
    }

    func debug(_ message: @autoclosure () -> String) {
        let msg = message()
        logger.debug("\(msg, privacy: .public)")
    }

    /// Logs a surfaced error (e.g. a player error) with its key-value context.
    func recordNonFatal(_ error: Error, userInfo: [String: String] = [:]) {
        let nsError = error as NSError
        let context = userInfo.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        let msg = "[\(category)] \(nsError.domain)(\(nsError.code)): \(nsError.localizedDescription) \(context)"
        logger.error("\(msg, privacy: .public)")
    }

    /// Logs the video currently being loaded. Called once per `load(video:)`.
    static func setVideoContext(id: String, title: String) {
        reportLog.notice("active video \(id, privacy: .public) (\(title.prefix(120), privacy: .public))")
    }

    /// Logs the video the user *intended* to play, before `load(video:)` runs, so a
    /// mismatch with the active video shows up in the log.
    static func setIntendedVideo(id: String, title: String) {
        reportLog.notice("intended video \(id, privacy: .public) (\(title.prefix(120), privacy: .public))")
    }

    /// Logs a slow time-to-first-frame (over 4 seconds) with the stream type used.
    static func recordSlowVideoLoad(
        videoId: String,
        elapsedMs: Int,
        streamType: String,
        hasError: Bool,
        errorDescription: String? = nil
    ) {
        reportLog.notice(
            "[SlowLoad] videoId=\(videoId, privacy: .public) ttff=\(elapsedMs)ms stream=\(streamType, privacy: .public) hasError=\(hasError) \(errorDescription ?? "", privacy: .public)"
        )
    }

    /// Logs a playback failure that was shown to the user.
    static func sendAutoPlaybackDiagnostic() {
        reportLog.error("[AutoDiagnostic] Playback failure, report_id=\(sessionReportID, privacy: .public)")
    }

    /// Logs when the video that reached readyToPlay (`activeId`) is not the one the user
    /// intended to play (`intendedId`).
    static func sendWrongVideoReport(
        intendedId: String,
        intendedTitle: String,
        activeId: String,
        activeTitle: String
    ) {
        let msg =
            "[WrongVideo] intended=\(intendedId) (\(intendedTitle.prefix(60))) active=\(activeId) (\(activeTitle.prefix(60)))"
        Logger(subsystem: appSubsystem, category: "WrongVideo").error("\(msg, privacy: .public)")
    }
}
