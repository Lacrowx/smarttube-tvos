import Foundation

/// Lets waiting requests start one at a time, at most one per `interval`, in the order they came.
public struct RequestPacer<ID: Hashable & Sendable>: Sendable {
    public enum Turn: Equatable, Sendable {
        case start(ID)
        case wait(TimeInterval)
        case idle
    }

    public let interval: TimeInterval
    private var waiting: [ID] = []
    private var lastStart: Date?

    public init(interval: TimeInterval) {
        self.interval = interval
    }

    public mutating func add(_ id: ID) {
        waiting.append(id)
    }

    /// Drops a request that no longer waits (cancelled), so it takes no turn.
    public mutating func remove(_ id: ID) {
        waiting.removeAll { $0 == id }
    }

    public mutating func next(now: Date) -> Turn {
        guard let first = waiting.first else { return .idle }
        // Negative after the clock was set back: waiting for it to catch up could take hours.
        if let lastStart, case let elapsed = now.timeIntervalSince(lastStart), (0..<interval).contains(elapsed) {
            return .wait(interval - elapsed)
        }
        waiting.removeFirst()
        lastStart = now
        return .start(first)
    }
}
