import Foundation
import SmartTubeCore
import os

/// Thin `os.Logger` wrapper that logs every message as public, so it is readable in a
/// `log collect` archive. Lines of a load start with its number and video (`LoadGeneration`).
/// The app sends no crash reports or analytics.
public struct AppLogger: Sendable {

    private static let reportLog = Logger(subsystem: appSubsystem, category: "Report")
    private let logger: Logger
    private let category: String

    init(subsystem: String = appSubsystem, category: String) {
        logger = Logger(subsystem: subsystem, category: category)
        self.category = category
    }

    func notice(_ message: @autoclosure () -> String) {
        let msg = LoadGeneration.logPrefix + message()
        logger.notice("\(msg, privacy: .public)")
    }

    func error(_ message: @autoclosure () -> String) {
        let msg = LoadGeneration.logPrefix + message()
        logger.error("\(msg, privacy: .public)")
    }

    func debug(_ message: @autoclosure () -> String) {
        let msg = LoadGeneration.logPrefix + message()
        logger.debug("\(msg, privacy: .public)")
    }

    func logError(_ error: Error, context: [String: String] = [:]) {
        let nsError = error as NSError
        let details = context.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        let msg =
            "\(LoadGeneration.logPrefix)[\(category)] \(nsError.domain)(\(nsError.code)): \(nsError.localizedDescription) \(details)"
        logger.error("\(msg, privacy: .public)")
    }

    /// Logs the video the user *intended* to play, before `load(video:)` runs, so a
    /// mismatch with the active video shows up in the log.
    static func logIntendedVideo(id: String, title: String) {
        reportLog.notice("intended video \(id, privacy: .public) (\(title.prefix(120), privacy: .public))")
    }

    /// Logs a slow time-to-first-frame (over 4 seconds) with the stream type used.
    static func logSlowVideoLoad(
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
}
