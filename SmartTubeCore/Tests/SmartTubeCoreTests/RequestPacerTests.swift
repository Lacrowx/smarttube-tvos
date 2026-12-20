import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Request pacer")
struct RequestPacerTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1000)

    @Test("Requests start in order, one per interval")
    func paced() {
        var pacer = RequestPacer<Int>(interval: 0.5)
        pacer.add(1)
        pacer.add(2)
        #expect(pacer.next(now: start) == .start(1))
        #expect(pacer.next(now: start.addingTimeInterval(0.25)) == .wait(0.25))
        #expect(pacer.next(now: start.addingTimeInterval(0.5)) == .start(2))
        #expect(pacer.next(now: start.addingTimeInterval(0.6)) == .idle)
    }

    @Test("A request that waited past its turn starts at once")
    func late() {
        var pacer = RequestPacer<Int>(interval: 0.5)
        pacer.add(1)
        #expect(pacer.next(now: start) == .start(1))
        pacer.add(2)
        #expect(pacer.next(now: start.addingTimeInterval(3)) == .start(2))
    }

    @Test("Setting the clock back doesn't hold the next request up")
    func clockSetBack() {
        var pacer = RequestPacer<Int>(interval: 0.5)
        pacer.add(1)
        pacer.add(2)
        #expect(pacer.next(now: start) == .start(1))
        #expect(pacer.next(now: start.addingTimeInterval(-3600)) == .start(2))
    }

    @Test("A removed request takes no turn")
    func removed() {
        var pacer = RequestPacer<Int>(interval: 0.5)
        pacer.add(1)
        pacer.add(2)
        pacer.add(3)
        pacer.remove(2)
        #expect(pacer.next(now: start) == .start(1))
        #expect(pacer.next(now: start.addingTimeInterval(0.5)) == .start(3))
        #expect(pacer.next(now: start.addingTimeInterval(1)) == .idle)
    }
}
