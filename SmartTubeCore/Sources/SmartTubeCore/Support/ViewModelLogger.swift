import Foundation
import os

// MARK: - ViewModelLogger
//
// Foundation-only logger for ViewModels that live in SmartTubeCore.
// Matches the notice/error/debug interface of SmartTubeTV's AppLogger, so a
// view model moved between the packages needs only a type-name substitution.

struct ViewModelLogger: Sendable {
    private let logger: Logger

    init(subsystem: String = appSubsystem, category: String) {
        logger = Logger(subsystem: subsystem, category: category)
    }

    func notice(_ message: String) {
        logger.notice("\(message, privacy: .public)")
    }

    func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
    }

}
