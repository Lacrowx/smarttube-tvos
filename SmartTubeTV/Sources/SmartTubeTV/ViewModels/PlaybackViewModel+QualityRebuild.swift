import AVFoundation
import SmartTubeCore

// MARK: - Quality switch for DASH/MP4-only videos

extension PlaybackViewModel {
    /// Like `attemptComposition` but a mid-playback swap: leaves playerInfo/availableFormats alone, no launchPhase2.
    func rebuildCompositionForQuality(videoURL: URL, audioURL: URL, seekTo: TimeInterval) async {
        guard let video = currentVideo else { return }
        let label = "quality/DASH"
        // The iOS UA works for Android-signed URLs too; the Android UA caused HTTP 403.
        let files = CompositionFiles(video: videoURL, audio: audioURL, userAgent: InnerTubeClients.iOS.userAgent)
        logStep("[\(label)] composing \(files.logDescription)")
        do {
            let composition = try await composition(of: files, timeout: .seconds(10), cached: true)
            // The track loads may outlast this video's load.
            guard isCurrentLoad(video) else { return }
            session.lastAttemptedStreamURL = videoURL
            isQualityChangePending = true
            let item = AVPlayerItem(asset: composition)
            let outcome = await install(item, for: video)
            switch outcome {
            case .ready:
                logStep("✅ [\(label)] ready")
                qualityItemDidBecomeReady(item, seekTo: seekTo)
            case .failed, .timedOut:
                logFailure(outcome, label: label)
                failQualityRebuild(video: video, error: outcome.error)
            case .superseded:
                return
            }
        } catch {
            guard isCurrentLoad(video) else { return }
            logStep("❌ [\(label)] \(error) — reloading", failed: true)
            failQualityRebuild(video: video, error: error)
        }
    }

    /// A DASH quality switch failed: back to Auto in the menu, then fresh stream URLs and a
    /// reload where it stopped.
    private func failQualityRebuild(video: Video, error: Error?) {
        selectedFormat = nil
        if statsForNerdsVisible { updateStatsSnapshot() }
        recoverFailedQualitySwitch(video: video, error: error)
    }
}
