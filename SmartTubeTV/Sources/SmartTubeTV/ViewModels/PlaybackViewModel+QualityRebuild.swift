import AVFoundation
import SmartTubeCore

// MARK: - Quality switch for DASH/MP4-only videos

extension PlaybackViewModel {
    /// Like `CompositionRoute` but a mid-playback swap: leaves playerInfo/availableFormats alone, no launchPhase2.
    func rebuildCompositionForQuality(videoURL: URL, audioURL: URL, seekTo: TimeInterval) async {
        let load = session
        let label = "quality/DASH"
        // The iOS UA works for Android-signed URLs too; the Android UA caused HTTP 403.
        let files = CompositionFiles(video: videoURL, audio: audioURL, userAgent: InnerTubeClients.iOS.userAgent)
        load.logStep("[\(label)] composing \(files.logDescription)")
        do {
            let composition = try await files.composition(timeout: .seconds(10), cached: true, in: environment)
            // The track loads may outlast this video's load.
            guard !Task.isCancelled else { return }
            load.lastAttemptedStreamURL = videoURL
            isQualityChangePending = true
            let item = AVPlayerItem(asset: composition)
            let outcome = await install(item, for: load)
            switch outcome {
            case .ready:
                load.logStep("✅ [\(label)] ready")
                qualityItemDidBecomeReady(item, seekTo: seekTo)
            case .failed, .timedOut:
                logFailure(outcome, label: label, in: load)
                failQualityRebuild(for: load, error: outcome.error)
            case .superseded:
                return
            }
        } catch {
            guard !Task.isCancelled else { return }
            load.logStep("❌ [\(label)] \(error) — reloading", failed: true)
            failQualityRebuild(for: load, error: error)
        }
    }

    /// A DASH quality switch failed: back to Auto in the menu, then fresh stream URLs and a
    /// reload where it stopped.
    private func failQualityRebuild(for load: PlaybackSession, error: Error?) {
        load.quality.selectedFormat = nil
        if statsForNerdsVisible { updateStatsSnapshot() }
        recoverFailedQualitySwitch(for: load, error: error)
    }
}
