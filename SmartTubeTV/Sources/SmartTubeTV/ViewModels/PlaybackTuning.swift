import Foundation

/// Playback timeouts and deadlines, in one place.
enum PlaybackTuning {
    /// Overall wait for the CDN to serve a freshly signed URL (it usually does after ~1.5 s).
    static let cdnReadinessDeadline: Duration = .seconds(8)
    /// Overall time for one WebM remux download (a header, the audio index or a segment).
    static let remuxFetchDeadline: Duration = .seconds(20)
    /// How long a new item may stay neither ready nor failed before its route gives up.
    static let itemStatusTimeout: Duration = .seconds(30)
    /// How long a stalled player gets to recover on its own before a seek nudges it.
    static let stallSelfHealWait: Duration = .seconds(2)
    /// How long a new item keeps its short startup forward buffer before the system default
    /// returns, so scrubbing has lookahead again.
    static let startupBufferResetDelay: Duration = .seconds(5)
    /// After the regular path's first frame, how long its 360p fast-start cap stays before the
    /// preferred quality's hints apply.
    static let fastStartRampDelay: Duration = .milliseconds(800)
    /// How long the progressive file plays before the background AndroidVR upgrade is tried.
    static let progressiveUpgradeDelay: Duration = .milliseconds(700)
}
