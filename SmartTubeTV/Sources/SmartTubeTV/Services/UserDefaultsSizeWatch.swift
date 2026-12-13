import Foundation
import os

private let defaultsLog = Logger(subsystem: appSubsystem, category: "UserDefaults")

/// tvOS ends an app whose UserDefaults pass 1 MB. The system warns first; this logs the
/// warning so a device log shows why the app was stopped.
public enum UserDefaultsSizeWatch {
    /// Call once at launch.
    @MainActor public static func start() {
        Task {
            for await _ in NotificationCenter.default.notifications(named: UserDefaults.sizeLimitExceededNotification) {
                defaultsLog.fault("UserDefaults passed the system's size limit; the app may be stopped")
            }
        }
    }
}
