import Foundation
import Testing

// MARK: - Waiting for async work in tests

/// Waits until `condition` holds, checking it after every `Task.yield()`, so the tasks under
/// test run without a guessed delay. Runs on the caller's actor. Records an issue at the
/// caller's line if the condition still doesn't hold after `timeout`.
///
/// The timeout is generous (the hosted CI runner is slow under `swift test --parallel`); a
/// passing wait returns as soon as the condition holds.
func waitForTasks(
    timeout: Duration = .seconds(10),
    isolation: isolated (any Actor)? = #isolation,
    sourceLocation: SourceLocation = #_sourceLocation,
    until condition: () -> Bool
) async {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition() {
        guard clock.now < deadline else {
            Issue.record("Condition still false after \(timeout)", sourceLocation: sourceLocation)
            return
        }
        await Task.yield()
    }
}

/// Holds requests until a test releases them.
@MainActor
final class Gate {
    private var continuations: [CheckedContinuation<Void, Never>?] = []
    var waiting: Int { continuations.count }

    func wait() async {
        await withCheckedContinuation { continuations.append($0) }
    }

    func release(_ index: Int) {
        continuations[index]?.resume()
        continuations[index] = nil
    }
}
