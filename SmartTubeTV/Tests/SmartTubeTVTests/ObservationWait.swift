import Observation

/// Returns once `condition` holds, re-checking it after every change to the observable state it
/// reads. For effects a view model applies in a task it doesn't expose; no polling, no sleep.
@MainActor
func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
    while !condition() {
        await withCheckedContinuation { continuation in
            withObservationTracking {
                _ = condition()
            } onChange: {
                continuation.resume()
            }
        }
    }
}
