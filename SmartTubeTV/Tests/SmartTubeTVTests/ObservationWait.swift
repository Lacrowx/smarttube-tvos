import Observation

/// Returns once `condition` holds, re-checking it after every change to the observable state it
/// reads. For effects a view model applies in a task it doesn't expose; no polling, no sleep.
/// Also ends when the test runs out of time, which otherwise takes the other tests down with it.
@MainActor
func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
    while !condition(), !Task.isCancelled {
        let (changes, continuation) = AsyncStream.makeStream(of: Void.self)
        withObservationTracking {
            _ = condition()
        } onChange: {
            continuation.finish()
        }
        for await _ in changes {}
    }
}
