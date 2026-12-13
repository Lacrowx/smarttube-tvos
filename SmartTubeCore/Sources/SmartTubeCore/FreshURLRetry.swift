import Foundation

/// Waiting for freshly signed stream URLs. Right after a `/player` answer the CDN refuses them
/// (403) for about 1.5 s, then serves them. Only that refusal and transient network errors are
/// retried, and every wait has one overall deadline.
public enum FreshURLRetry {

    /// Pause between two tries: the CDN usually serves a fresh URL on the third.
    public static let interval: Duration = .milliseconds(750)

    /// Whether a failed try is worth another: a 403, or a network error that may pass.
    public static func isRetryable(status: Int?, error: (any Error)?) -> Bool {
        if status == 403 { return true }
        guard let code = (error as? URLError)?.code else { return false }
        let transient: Set<URLError.Code> = [
            .timedOut, .networkConnectionLost, .cannotConnectToHost, .notConnectedToInternet,
            .dnsLookupFailed, .cannotFindHost,
        ]
        return transient.contains(code)
    }

    /// Runs `attempt` until it asks for no retry or `deadline` would pass before the next try;
    /// returns the last value. `attempt` gets the time left, to bound its request.
    public static func run<Value>(
        deadline: Duration,
        interval: Duration = interval,
        now: () -> ContinuousClock.Instant = { .now },
        sleep: (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        attempt: (_ remaining: Duration) async -> (value: Value, retry: Bool)
    ) async -> Value {
        let end = now().advanced(by: deadline)
        while true {
            let result = await attempt(now().duration(to: end))
            guard result.retry, !Task.isCancelled, now().duration(to: end) > interval else { return result.value }
            await sleep(interval)
        }
    }

    /// A request timeout in seconds: `cap`, or less when less time is left.
    public static func requestTimeout(remaining: Duration, cap: TimeInterval) -> TimeInterval {
        let (seconds, attoseconds) = remaining.components
        return min(cap, max(0, Double(seconds) + Double(attoseconds) / 1e18))
    }
}
