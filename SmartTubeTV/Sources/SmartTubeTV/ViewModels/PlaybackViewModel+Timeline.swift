import SmartTubeCore

private let playerLog = AppLogger(category: "Player")

// MARK: - The load's timeline

extension PlaybackViewModel {
    /// Logs `step` and adds it to the load's timeline. A step of a load that was replaced
    /// meanwhile is only logged.
    func logStep(_ step: String, failed: Bool = false) {
        let load = LoadGeneration.current ?? currentLoad
        LoadGeneration.$current.withValue(load) {
            if failed { playerLog.error(step) } else { playerLog.notice(step) }
        }
        if load.number == session.generation { session.timeline.add(step) }
    }

    /// The current load's steps and requests so far, oldest first.
    var timelineLines: [String] {
        session.timeline.lines(entries: ResponseJournal.shared.entries, videoId: currentVideo?.id ?? "")
    }
}
