import AVFoundation
import SmartTubeCore
import os

private let playerLog = AppLogger(category: "Player")

// MARK: - Load Video Lifecycle

extension PlaybackViewModel {

    /// Plays `video`. The video it replaces goes into the history Previous Video goes back
    /// through, unless `addingCurrentToHistory` is false (Previous Video itself).
    public func load(video: Video, addingCurrentToHistory: Bool = true) {
        playerLog.notice(
            "[load] load() called — id=\(video.id) currentVideo=\(self.currentVideo?.id ?? "nil") isLoading=\(self.isLoading) player.item=\(self.player.currentItem != nil)"
        )
        playerLog.notice("[benchmark] load started — videoId=\(video.id) title=\(video.title)")
        if currentVideo?.id == video.id, !isLoading {
            playerLog.notice("[load] re-opening same video \(video.id) — stop() may have deactivated AVAudioSession")
        } else if let prev = currentVideo, prev.id != video.id, !isLoading {
            playerLog.notice("[load] switching from \(prev.id) to \(video.id) after stop()")
        }
        // If the exact same video is already being loaded, ignore the duplicate call.
        // SwiftUI can trigger load() multiple times during a single navigation (e.g.
        // selectedVideo binding re-evaluated while a queue autoplay is in flight).
        // Each duplicate would spawn its own loadAsync and its own burst of log lines.
        if currentVideo?.id == video.id, isLoading {
            playerLog.notice("[load] already loading \(video.id) — ignoring duplicate call")
            return
        }
        playerLog.notice("[load] active video \(video.id) (\(video.title.prefix(120)))")
        // A pick (a related video, Previous) replaces the countdown to the recommendation.
        cancelUpNext()
        if reopenParkedItem(of: video) { return }
        let last = session
        session = PlaybackSession(
            of: video, generation: last.generation &+ 1, api: api, stage: stage, environment: environment)
        loadTitles(of: session)
        // Different video or parked item expired — clear parked state and tear down old item.
        if parkedVideoId != nil {
            stage.removeItem()
            parkedVideoId = nil
        }

        // Report watchtime for the video being replaced before tearing it down.
        // This is the only opportunity when switching via load() directly (e.g. autoplay),
        // since stop()/suspend() are not called in that path.
        if settings.historyState == .enabled, last.duration > 0 {
            let flush = tracker.transition(
                to: video.id, cpn: InnerTubeAPI.generateCPN(),
                flushPosition: last.currentTime, flushDuration: last.duration)
            Task { await flush() }
        } else {
            tracker.transition(
                to: video.id, cpn: InnerTubeAPI.generateCPN(),
                flushPosition: 0, flushDuration: 0)
        }

        // #150: on-device history, kept alongside the account reporting (which YouTube
        // doesn't always credit for device-code sign-in).
        if settings.historyState == .enabled {
            LocalWatchHistoryStore.shared.record(video)
        }

        // Stop and clear the current item immediately so the previous frame
        // is not visible while the next video is loading.
        player.pause()
        stage.removeItem()
        controlsVisible = false
        controlsTimer?.cancel()

        // A reload of the same video is no step back.
        if addingCurrentToHistory, last.hasVideo, last.video.id != video.id {
            history.append(last.video)
        }
        hasPrevious = !history.isEmpty
        AVAssetTrackCache.shared.clear()

        // Show the loading spinner synchronously — set before the Task starts so the
        // first frame of PlayerView already has isLoading=true. Without this, there is a
        // one-frame gap (one run-loop cycle) where the PlayerView renders with isLoading=false,
        // making the spinner invisible until the Task runs.
        // isLoading = false is set in the .readyToPlay observer so the spinner stays until the first frame is ready
        // (#53).
        isLoading = true
        session.start { [session] in await self.loadAsync(session) }

        // Prefetch now so the whole video duration is warm-up time.
        let queueIndex = video.playlistId == CurrentQueueStore.playlistID ? video.playlistIndex : nil
        Task { await CurrentQueueStore.shared.setPlayingIndex(queueIndex, videoId: video.id) }
        if let nextIndex = queueIndex.map({ $0 + 1 }) {
            prefetchQueueVideo(at: nextIndex)
            hasNext = true
        }
    }

    /// A parked, still-ready item for the same video plays on, which skips the exhaustiveRetry race.
    /// Its session (route, answers) stays too.
    private func reopenParkedItem(of video: Video) -> Bool {
        guard parkedVideoId == video.id, let item = player.currentItem,
            environment.itemStatuses.status(of: item) == .readyToPlay
        else { return false }
        session.reopen()
        logStep("re-opened the parked item")
        parkedVideoId = nil
        currentVideo = video
        loadTitles(of: session)
        // Re-wire the observers stop() removed (end of playback among them) and the stall
        // observer on the still-alive item.
        setupRateObserver()
        setupPlaybackFailureObservers()
        observeStalls(of: item, for: session)
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            playerLog.error("[fix12] AVAudioSession setActive failed: \(error.localizedDescription)")
        }
        setupRemoteCommandCenter()
        player.rate = Float(effectivePlaybackSpeed)
        isPlaying = true
        return true
    }

    // MARK: - Cleanup

    public func stop() {
        playerLog.notice(
            "[stop] stop() called — currentVideo=\(self.currentVideo?.id ?? "nil") currentTime=\(Int(self.currentTime))s isLoading=\(self.isLoading)"
        )
        if settings.historyState == .enabled, duration > 0 {
            let pos = self.currentTime
            let dur = self.duration
            Task {
                await self.tracker.checkpoint(position: pos, duration: dur)
                playerLog.notice("Saved position \(Int(pos))s for stop")
            }
        }
        player.pause()
        // A stale exhaustiveRetry must not call replaceCurrentItem after stop() returns.
        session.stop()
        // Keep the parked item so a same-video re-open can reuse it; load() clears it for another video.
        parkedVideoId = currentVideo?.id
        resumesInForeground = false
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            playerLog.error("AVAudioSession deactivation failed: \(error.localizedDescription)")
        }
        cancelUpNext()
        AVAssetTrackCache.shared.clear()
        endObserverTask?.cancel()
        endObserverTask = nil
        // Defense in depth: a live rateObserver could start a retry after stop(); it is re-established in loadAsync().
        rateObserver?.invalidate()
        rateObserver = nil
        stopPlaybackFailureObservers()
        clearNowPlayingInfo()
        removeOwnRemoteCommandTargets()
        if let obs = audioSessionObserver {
            NotificationCenter.default.removeObserver(obs)
            audioSessionObserver = nil
        }
    }
}
