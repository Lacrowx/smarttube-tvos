import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - NotificationObservationTests
//
// The view models' notification loops used to `continue` once their owner was gone, so
// every released view model left a task waiting forever.

@MainActor
private final class Observer {}

@Suite("Notification observation ends with its owner")
@MainActor
struct NotificationObservationTests {

    @Test("the loop handles notifications while the owner lives and ends after it is gone")
    func endsWhenOwnerIsGone() async {
        let name = Notification.Name("test.observation.\(UUID().uuidString)")
        var owner: Observer? = Observer()
        var handled = 0
        let task = observeNotifications(named: name, for: owner ?? Observer()) { _, _ in handled += 1 }

        // The loop subscribes once the task starts; post until it has seen one.
        for _ in 0..<500 where handled == 0 {
            NotificationCenter.default.post(name: name, object: nil)
            await Task.yield()
        }
        #expect(handled > 0)

        owner = nil
        let before = handled
        NotificationCenter.default.post(name: name, object: nil)
        await task.value
        #expect(handled == before)
        #expect(owner == nil)
    }
}
