import Foundation

/// Playback timeouts and deadlines, in one place.
enum PlaybackTuning {
    /// Overall wait for the CDN to serve a freshly signed URL (it usually does after ~1.5 s).
    static let cdnReadinessDeadline: Duration = .seconds(8)
    /// How long a video whose stereo streams are ready waits for its surround sound (the TV sign-in's answer
    /// comes about 2 s later at a cold start).
    static let surroundSoundDeadline: Duration = .seconds(5)
    /// Overall time until a stream server answers for a part of a file, retries included.
    static let fileRequestDeadline: Duration = .seconds(20)
    /// The same for the index of a file whose stream another one can replace.
    static let indexDeadline: Duration = .seconds(5)
    /// The same for the exact frame rate of an HLS stream, which also starts without it.
    static let frameRateDeadline: Duration = .seconds(2)
    /// How long a SABR request may go without an answer or its next bytes, in seconds.
    static let sabrRequestTimeout: TimeInterval = 10
    /// The longest wait YouTube may ask for before a SABR request is repeated: AVPlayer gives up on a segment then.
    static let sabrMaximumPause: Duration = .seconds(5)
    /// How long a file that can be had from two places may keep AVPlayer waiting at one of them. AVPlayer gives up on
    /// a segment after about 5 s without a byte, so the other one needs its turn before that.
    static let alternativeDeadline: Duration = .seconds(3)
    /// How long a new item may stay neither ready nor failed before its route gives up: the last resort, as AVPlayer
    /// doesn't report every stream that never comes.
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
    /// How long a composition's video and audio files may take to load their tracks.
    static let compositionTrackLoadTimeout: Duration = .seconds(3)
    /// The same for a client exempt from `rqh=1`, whose stalls are more likely and whose fast
    /// files load in ~0.4 s.
    static let rqhExemptTrackLoadTimeout: Duration = .seconds(2)
    /// How long the 128 KB probe of an `rqh=1` file may take before the CDN counts as stalling.
    static let rqhProbeTimeout: Duration = .milliseconds(1500)
    /// How long a video waits for the TV to switch to its mode (Match Content), which takes a TV up to a
    /// few seconds.
    static let displaySwitchDeadline: Duration = .seconds(5)
    static let displaySwitchPollInterval: Duration = .milliseconds(50)
    /// How long after the request tvOS may take to report that the TV is switching.
    static let displaySwitchReportDelay: Duration = .milliseconds(200)
    /// How long the Up Next card counts down before autoplay starts the recommendation.
    static let upNextCountdownSeconds = 8
    /// How many seconds of the video the button that goes back to a skipped segment stays.
    static let skipReturnSeconds: TimeInterval = 8
}
