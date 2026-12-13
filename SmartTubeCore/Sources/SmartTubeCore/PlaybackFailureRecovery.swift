import Foundation

// MARK: - PlaybackFailureRecovery

/// How often the player reloads a video whose stream failed while it played (a segment the CDN
/// refused, say). A reload fetches fresh stream URLs and resumes where the video stopped; this
/// budget keeps a stream that fails every time from reloading forever.
public struct PlaybackFailureRecovery: Sendable {
    /// Reloads allowed for one video within `window`.
    public static let maximumReloads = 2
    /// Reloads older than this no longer count: the video played fine in between, so a new
    /// failure gets a fresh try.
    public static let window: TimeInterval = 2 * 60

    private var videoId: String?
    private var reloads: [Date] = []

    public init() {}

    /// Counts a failure of `videoId` at `now` and says whether to reload the video.
    public mutating func shouldReload(videoId: String, now: Date) -> Bool {
        if videoId != self.videoId {
            self.videoId = videoId
            reloads = []
        }
        reloads.removeAll { now.timeIntervalSince($0) >= Self.window }
        guard reloads.count < Self.maximumReloads else { return false }
        reloads.append(now)
        return true
    }
}
