import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

/// The recommendation autoplay is about to play, and the seconds left until it does.
struct UpNextCountdown: Equatable {
    let video: Video
    var secondsLeft: Int
}

extension PlaybackViewModel {
    /// Shows the Up Next card for `next` and counts it down: true when it ran out, false when
    /// it was cancelled (the player stopped, or Select already played the video).
    func countDownToUpNext(_ next: Video) async -> Bool {
        guard upNextCountdownSeconds > 0 else { return true }
        playerLog.notice("Up Next: counting down to id=\(next.id)")
        upNext = UpNextCountdown(video: next, secondsLeft: upNextCountdownSeconds)
        while let countdown = upNext, countdown.video.id == next.id, countdown.secondsLeft > 0 {
            do {
                try await Task.sleep(for: .seconds(1))
            } catch {
                return false
            }
            upNext?.secondsLeft -= 1
        }
        guard upNext?.video.id == next.id else { return false }
        upNext = nil
        return true
    }

    /// Select on the Up Next card: plays the video without waiting out the countdown.
    func playUpNextNow() {
        guard let next = upNext?.video else { return }
        cancelUpNext()
        playerLog.notice("Up Next: playing id=\(next.id) now")
        AppLogger.logIntendedVideo(id: next.id, title: next.title)
        load(video: next)
    }

    /// Stops what plays after the ended video: the countdown, and the pick before it starts.
    func cancelUpNext() {
        upNext = nil
        playbackEndTask?.cancel()
    }
}
