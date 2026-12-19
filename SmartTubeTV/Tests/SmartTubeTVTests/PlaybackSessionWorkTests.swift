import Foundation
import Testing

@testable import SmartTubeTV

@Suite("The work of a load")
@MainActor
struct PlaybackSessionWorkTests {
    @Test("A load knows which of its tasks still run, and they end with it")
    func running() async {
        let load = PlaybackSession()
        let gate = Gate()
        await gate.hold("running")
        let running = load.run(.phase2) { await gate.pass("running") }
        await load.run(.audioOnly) {}.value
        #expect(load.isRunning(.phase2))
        #expect(!load.isRunning(.audioOnly))

        load.end()
        #expect(running.isCancelled)
        #expect(!load.isRunning(.phase2))
        await gate.release("running")
    }

    @Test("A page over the player stops every task but those that can't start playback")
    func suspended() async {
        let load = PlaybackSession()
        let gate = Gate()
        await gate.hold("running")
        for kind in PlaybackSession.Work.allCases { load.run(kind) { await gate.pass("running") } }

        load.suspend()

        let goingOn = load.work.filter { !$0.value.isCancelled }.keys
        #expect(Set(goingOn) == [.phase2, .duration, .stalls, .menu])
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
