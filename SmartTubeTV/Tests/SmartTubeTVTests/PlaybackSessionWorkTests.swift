import Foundation
import Testing

@testable import SmartTubeTV

@Suite("The work of a load")
@MainActor
struct PlaybackSessionWorkTests {
    @Test("A finished task is let go, one that still runs ends with the load")
    func otherTasks() async {
        let load = PlaybackSession()
        let gate = Gate()
        await gate.hold("running")
        let running = load.run { await gate.pass("running") }
        await load.run {}.value
        #expect(load.otherTasks.count == 1)

        load.end()
        #expect(running.isCancelled)
        #expect(load.otherTasks.isEmpty)
        await gate.release("running")
    }

    @Test("Another task of a kind ends the last one, also when that one starts it")
    func replaced() async throws {
        let load = PlaybackSession()
        var second: Task<Void, Never>?
        let first = load.run(.retry) { second = load.run(.retry) {} }
        await first.value
        let replacement = try #require(second)
        #expect(first.isCancelled)
        #expect(!replacement.isCancelled)
        #expect(load.work[.retry] == replacement)
    }
}
