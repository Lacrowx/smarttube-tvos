import SmartTubeCore

// MARK: - The load's timeline

extension PlaybackViewModel {
    /// Logs `step` and adds it to the timeline of the load the player is on.
    func logStep(_ step: String, failed: Bool = false) {
        session.logStep(step, failed: failed)
    }

    /// The current load's steps and requests so far, oldest first.
    var timelineLines: [String] {
        session.timeline.lines(entries: ResponseJournal.shared.entries, videoId: currentVideo?.id ?? "")
    }
}
