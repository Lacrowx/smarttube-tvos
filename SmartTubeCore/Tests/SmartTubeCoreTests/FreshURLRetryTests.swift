import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - FreshURLRetryTests
//
// Right after a `/player` answer the CDN refuses fresh stream URLs for about 1.5 s. The wait
// for them retries only that refusal and transient network errors, within one deadline.

@Suite("Fresh URL retry")
struct FreshURLRetryTests {

    /// A fake clock: `sleep` advances `now` instead of waiting.
    private final class FakeTime: @unchecked Sendable {
        var now = ContinuousClock.now
        var sleeps: [Duration] = []
        func sleep(_ duration: Duration) {
            sleeps.append(duration)
            now = now.advanced(by: duration)
        }
    }

    @Test func retryableAnswers() {
        #expect(FreshURLRetry.isRetryable(status: 403, error: nil))
        #expect(FreshURLRetry.isRetryable(status: nil, error: URLError(.timedOut)))
        #expect(FreshURLRetry.isRetryable(status: nil, error: URLError(.networkConnectionLost)))
        #expect(!FreshURLRetry.isRetryable(status: 404, error: nil))
        #expect(!FreshURLRetry.isRetryable(status: 500, error: nil))
        #expect(!FreshURLRetry.isRetryable(status: nil, error: URLError(.cancelled)))
        #expect(!FreshURLRetry.isRetryable(status: nil, error: URLError(.badURL)))
    }

    @Test func stopsAtTheFirstAnswerNotToRetry() async {
        let time = FakeTime()
        var attempts = 0
        let value = await FreshURLRetry.run(
            deadline: .seconds(8), interval: .milliseconds(750), now: { time.now }, sleep: { time.sleep($0) },
            attempt: { _ -> (value: Int, retry: Bool) in
                attempts += 1
                return attempts < 3 ? (403, true) : (200, false)
            })
        #expect(value == 200)
        #expect(attempts == 3)
        #expect(time.sleeps == [.milliseconds(750), .milliseconds(750)])
    }

    @Test func givesUpAtTheDeadline() async {
        let time = FakeTime()
        var attempts = 0
        let value = await FreshURLRetry.run(
            deadline: .seconds(3), interval: .milliseconds(750), now: { time.now }, sleep: { time.sleep($0) },
            attempt: { _ -> (value: Int, retry: Bool) in
                attempts += 1
                return (403, true)
            })
        #expect(value == 403)
        // Tries at 0, 0.75, 1.5 and 2.25 s; another wait would pass the 3 s deadline.
        #expect(attempts == 4)
    }

    @Test func eachTryGetsTheTimeLeft() async {
        let time = FakeTime()
        var timeouts: [Duration] = []
        _ = await FreshURLRetry.run(
            deadline: .seconds(2), interval: .milliseconds(750), now: { time.now }, sleep: { time.sleep($0) },
            attempt: { remaining -> (value: Int, retry: Bool) in
                timeouts.append(remaining)
                time.sleep(.milliseconds(500))  // the request itself takes time
                return (403, true)
            })
        #expect(timeouts == [.seconds(2), .milliseconds(750)])
    }

    @Test func requestTimeoutIsCappedByTheTimeLeft() {
        #expect(FreshURLRetry.requestTimeout(remaining: .seconds(4), cap: 15) == 4)
        #expect(FreshURLRetry.requestTimeout(remaining: .seconds(40), cap: 15) == 15)
        #expect(FreshURLRetry.requestTimeout(remaining: .milliseconds(250), cap: 15) == 0.25)
    }
}
