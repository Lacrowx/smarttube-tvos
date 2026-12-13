import Foundation
import SmartTubeCore

/// One fallback client that `exhaustiveRetry` asks for a playable stream.
enum FallbackSource: Equatable, Sendable {
    case visionOS
    case androidVR
    /// The TV client with the TV sign-in; only asked when signed in.
    case signedInTV
    case iOS
    /// The Android client's progressive (muxed) file: the last resort.
    case androidProgressive
}

/// The order and the stop rules of the playback fallback clients.
enum FallbackCascade {
    /// A second pass runs only after a network error; never for "no playable stream".
    static let maxPasses = 2

    /// The clients of one pass, in the order they are asked.
    static func sources(signedIn: Bool) -> [FallbackSource] {
        var sources: [FallbackSource] = [.visionOS, .androidVR]
        if signedIn { sources.append(.signedInTV) }
        sources += [.iOS, .androidProgressive]
        return sources
    }

    /// A blocked-network answer from any client stops the cascade at once.
    static func stopsCascade(_ error: any Error) -> Bool {
        if case APIError.ipBlocked = error { return true }
        return false
    }

    /// Whether a request failed for a network reason, which is worth another pass.
    static func isNetworkError(_ error: any Error) -> Bool {
        error is URLError
    }

    /// Whether another pass follows a failed one.
    static func runsAnotherPass(after pass: Int, sawNetworkError: Bool) -> Bool {
        sawNetworkError && pass < maxPasses
    }

    /// The status text shown under the spinner while a pass runs.
    static func statusMessage(pass: Int) -> String {
        pass == 1 ? "Trying alternative sources\u{2026}" : "Retrying (\(pass)/\(maxPasses))\u{2026}"
    }
}
