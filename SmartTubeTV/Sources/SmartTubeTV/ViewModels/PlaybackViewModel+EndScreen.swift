import AVFoundation
import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

extension PlaybackViewModel {
    /// The creator's end cards the player offers now: none before the end screen starts, or
    /// with Settings › End Cards off.
    var endScreenCards: [EndCard] {
        guard settings.endCardsEnabled, endScreenStarted else { return [] }
        return EndScreen.offered(endCards)
    }

    /// The bubble with the cards. It steps aside for the Skip button, which sits in its corner.
    var showsEndScreenBubble: Bool {
        !endScreenCards.isEmpty && currentToastSegment == nil
    }

    /// The video has ended: the Up Next countdown runs, or nothing plays next.
    var playbackHasEnded: Bool { upNext != nil || videoEnded }

    /// How much of the wait for the next video is left (1 → 0), for the line around the bubble.
    /// Reads the player's clock rather than `currentTime`, which only moves every half second.
    /// `upNextLeft`: the Up Next countdown's seconds left, between its one-second steps.
    func endScreenRemaining(upNextLeft: TimeInterval?) -> Double {
        let playerTime = player.currentTime().seconds
        return EndScreen.remainingFraction(
            of: endCards, at: playerTime.isFinite ? playerTime : currentTime, duration: duration,
            upNextSeconds: TimeInterval(upNext.map { _ in upNextCountdownSeconds } ?? expectedUpNextSeconds),
            upNextLeft: upNextLeft)
    }

    /// The Up Next countdown that will follow the video: only for a recommendation that autoplay
    /// picks (a queue plays on at once; shuffle and loop don't count down).
    private var expectedUpNextSeconds: Int {
        let fromQueue = currentVideo?.playlistId == CurrentQueueStore.playlistID
        let countsDown =
            settings.autoplayEnabled && !settings.shuffleEnabled && !settings.loopEnabled && !fromQueue
            && !relatedVideos.isEmpty
        return countsDown ? upNextCountdownSeconds : 0
    }

    func updateEndScreen(at time: TimeInterval) {
        let started = !EndScreen.cards(endCards, at: time).isEmpty
        guard started != endScreenStarted else { return }
        endScreenStarted = started
        endScreenPick = nil
        leftEndScreenCards = false
    }

    /// Left and Right on the remote: the first press highlights the first or last card; Left past
    /// the first card lets go of the highlight.
    func moveEndScreenPick(by step: Int) {
        let count = endScreenCards.count
        guard count > 0 else { return }
        guard let pick = endScreenPick else {
            endScreenPick = step > 0 ? 0 : count - 1
            return
        }
        let next = pick + step
        endScreenPick = next < 0 ? nil : min(next, count - 1)
    }

    /// Up or Down on the remote: the first press highlights the first card, the next lets go of it.
    func enterOrLeaveEndScreenCards() {
        if endScreenPick == nil {
            moveEndScreenPick(by: 1)
        } else {
            endScreenPick = nil
            leftEndScreenCards = true
        }
    }

    /// Select on the highlighted card: a video plays like a related one; a playlist opens over the
    /// player. The Up Next countdown stops either way, or it would play on under
    /// the page.
    func chooseEndScreenPick(openPage: (PlayerPage) -> Void) {
        let cards = endScreenCards
        guard let pick = endScreenPick, cards.indices.contains(pick) else { return }
        let card = cards[pick]
        cancelUpNext()
        endScreenPick = nil
        switch EndScreen.target(of: card) {
        case .video(let id):
            AppLogger.logIntendedVideo(id: id, title: card.title)
            load(video: Video(id: id, title: card.title, channelTitle: "", thumbnailURL: card.thumbnailURL))
        case .playlist(let id):
            playerLog.notice("[endCard] playlist \(id)")
            openPage(.playlist(id: id, title: card.title))
        case nil:
            break
        }
    }

    #if DEBUG
    /// Testing only (no scrubbing in automated runs): `--uitesting-seek-to-end-screen` jumps to
    /// two seconds before the end screen once the cards have loaded and the video plays (a seek
    /// before that is lost). Tells TVEndScreenUITests that the cards arrived, so a failed fetch
    /// isn't taken for an end screen that doesn't show.
    func seekToEndScreenIfTesting() {
        guard ProcessInfo.processInfo.arguments.contains("--uitesting-seek-to-end-screen"),
            let startMs = EndScreen.offered(endCards).map(\.startMs).min()
        else { return }
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("com.void.smarttube.endcards.ready" as CFString), nil, nil, true)
        Task { [weak self] in
            for _ in 0..<120 where self?.player.timeControlStatus != .playing {
                try? await Task.sleep(for: .milliseconds(500))
            }
            self?.seek(to: max(0, TimeInterval(startMs) / 1000 - 2))
        }
    }
    #endif
}
