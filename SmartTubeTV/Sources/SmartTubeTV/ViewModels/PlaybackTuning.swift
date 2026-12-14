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
}
