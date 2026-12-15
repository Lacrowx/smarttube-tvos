import SmartTubeCore

// MARK: - Which load a task works for
//
// A stream attempt can run long after its load was replaced: a fallback waiting on a slow
// client, the AV1 index fetch, the WebM server start. `load()` and `close()` bump
// `loadGeneration`; a task started for a load carries that load's number (`LoadGeneration`),
// and every write of player state checks `isCurrentLoad(_:)` first, so an old attempt can't
// leave its user agent, quality cap or formats on the next video.

/// The load generation the running task works for; nil in a task not started for a load.
enum LoadGeneration {
    @TaskLocal static var current: Int?
}

extension PlaybackViewModel {
    /// Whether the running task may still write `video`'s player state: it is not cancelled,
    /// `video` is still the current one, and no `load()` or `close()` came since its load began.
    func isCurrentLoad(_ video: Video) -> Bool {
        guard !Task.isCancelled, currentVideo?.id == video.id else { return false }
        // A task not started for a load can't tell which load it serves: once the player has
        // closed, it serves none.
        return LoadGeneration.current.map { $0 == session.generation } ?? !isClosed
    }

    /// A task that works for the current load: `isCurrentLoad` turns false in it once another
    /// load starts or the player closes. Every task that may start a stream is started this
    /// way, so it never carries the number of a load it didn't start for. Started from a task
    /// of an older load, it keeps that load's number.
    func loadBoundTask(
        priority: TaskPriority? = nil, _ operation: @escaping @MainActor () async -> Void
    ) -> Task<Void, Never> {
        task(forLoad: LoadGeneration.current ?? session.generation, priority: priority, operation)
    }

    /// A task that works for the load numbered `generation`. `load()` starts its own with the
    /// number it has just taken, whichever task it is called from (autoplay calls it from the
    /// last video's).
    func task(
        forLoad generation: Int, priority: TaskPriority? = nil, _ operation: @escaping @MainActor () async -> Void
    ) -> Task<Void, Never> {
        Task(priority: priority) { @MainActor in
            await LoadGeneration.$current.withValue(generation) { await operation() }
        }
    }

    /// Starts keeping the position while a reload's new item loads (`isQualityChangePending`).
    /// Returns the ticket that ends it (`endPositionHold`).
    func beginPositionHold() -> Int {
        isQualityChangePending = true
        return positionHoldTicket
    }

    /// Ends the hold `ticket` began, unless a later reload or quality change has set the flag
    /// since: a cancelled reload must not end its successor's hold.
    func endPositionHold(_ ticket: Int) {
        if positionHoldTicket == ticket { isQualityChangePending = false }
    }
}
