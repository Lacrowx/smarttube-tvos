import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("Load timeline")
struct LoadTimelineTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    private func request(
        _ endpoint: String, at seconds: TimeInterval, load: Int? = 1, videoId: String? = "v", problem: String? = nil
    ) -> ResponseJournal.Entry {
        ResponseJournal.Entry(
            id: 1, time: start.addingTimeInterval(seconds), endpoint: endpoint, client: "TV", status: 200, bytes: 10,
            milliseconds: 340, load: load, videoId: videoId, problem: problem)
    }

    @Test("steps and the load's requests are listed by time")
    func merges() {
        var timeline = LoadTimeline(start: start)
        timeline.add("cache miss", at: start.addingTimeInterval(0.1))
        timeline.add("answer: 12 formats", at: start.addingTimeInterval(0.9))
        let entries = [request("player", at: 0.5), request("next", at: 1.5, problem: "HTTP error")]
        #expect(
            timeline.lines(entries: entries, videoId: "v") == [
                "+0.1s cache miss",
                "+0.5s asked TV /player: 200, 340 ms",
                "+0.9s answer: 12 formats",
                "+1.5s asked TV /next: HTTP error, 340 ms",
            ])
    }

    @Test("requests of a prefetch, another video or an earlier run are left out")
    func foreignRequests() {
        let entries = [
            request("player", at: 1, load: nil), request("player", at: 1, videoId: "other"), request("player", at: -60),
        ]
        #expect(LoadTimeline(start: start).lines(entries: entries, videoId: "v").isEmpty)
    }

    @Test("only the last 100 steps stay")
    func limit() {
        var timeline = LoadTimeline(start: start)
        for number in 1...120 { timeline.add("step \(number)", at: start) }
        #expect(timeline.steps.count == 100)
        #expect(timeline.steps.first?.text == "step 21")
    }

    @Test("a step of a replaced load stays out of the next load's timeline")
    @MainActor
    func replacedLoad() async {
        let vm = PlaybackFixtures.player(api: FakePlaybackAPI())
        vm.currentVideo = PlaybackFixtures.video("v")
        let replaced = vm.session
        vm.session = PlaybackSession(of: PlaybackFixtures.video("v"), generation: 1)
        await replaced.run(.retry) { replaced.logStep("late") }.value
        await vm.session.run(.retry) { [load = vm.session] in load.logStep("current") }.value
        vm.logStep("outside a task")
        #expect(vm.session.timeline.steps.map(\.text) == ["current", "outside a task"])
    }
}

// load() writes the shared queue store's playing index.
extension CurrentQueueStoreSharedSuites {
    @Suite("Timeline of a load that fails")
    @MainActor
    struct FailedLoadTimelineTests {
        @Test("it says what was tried and how it ended")
        func failedLoad() async {
            let api = FakePlaybackAPI()
            let vm = PlaybackFixtures.player(api: api)
            vm.load(video: PlaybackFixtures.video("v"))
            await vm.session.loadTask?.value
            let steps = vm.session.timeline.steps.map(\.text)
            #expect(steps.first?.hasPrefix("cache miss") == true)
            #expect(steps.contains { $0.hasPrefix("❌") })
            #expect(vm.error != nil)
        }
    }
}
