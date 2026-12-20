import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - VideoAgeTests

@Suite("Video age in the player")
struct VideoAgeTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let english = Locale(identifier: "en_US")

    private func label(secondsAgo: TimeInterval) -> String? {
        VideoAge.label(publishedAt: now.addingTimeInterval(-secondsAgo), now: now, locale: english)
    }

    private static let day: TimeInterval = 86_400
    private static let steps: [(secondsAgo: TimeInterval, label: String)] = [
        (90, "1 minute ago"), (5 * 3_600, "5 hours ago"), (3 * day, "3 days ago"),
        (14 * day, "2 weeks ago"), (60 * day, "2 months ago"), (400 * day, "1 year ago"),
    ]

    @Test("The age reads in YouTube's steps")
    func steps() {
        for step in Self.steps {
            #expect(label(secondsAgo: step.secondsAgo) == step.label)
        }
    }

    @Test("A date parsed from \"2 years ago\" reads \"2 years ago\" again, also a while later")
    func roundTrip() {
        #expect(label(secondsAgo: 2 * 365 * 86_400) == "2 years ago")
        #expect(label(secondsAgo: 2 * 365 * 86_400 + 3_600) == "2 years ago")
        #expect(label(secondsAgo: 6 * 30 * 86_400) == "6 months ago")
    }

    @Test("A date slightly ahead reads as just now; a premiere still to come has no age")
    func future() {
        #expect(label(secondsAgo: -300) == "1 minute ago")
        #expect(label(secondsAgo: -3 * Self.day) == nil)
    }

    @Test("Just under a year is 11 months, not 12")
    func almostAYear() {
        #expect(label(secondsAgo: 362 * Self.day) == "11 months ago")
        #expect(label(secondsAgo: 365 * Self.day) == "1 year ago")
    }

    @Test("The date text gives the day, with or without a prefix")
    func dateText() throws {
        let plain = try #require(InnerTubeAPI.dateFromDateText("Dec 11, 2026"))
        let streamed = try #require(InnerTubeAPI.dateFromDateText("Streamed live on Dec 11, 2026"))
        #expect(plain == streamed)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let day = calendar.dateComponents([.year, .month, .day], from: plain)
        #expect(day == DateComponents(year: 2026, month: 12, day: 11))
        #expect(InnerTubeAPI.dateFromDateText("5 hours ago") == nil)
    }

    /// A watch-page response with this primary info, nested as YouTube nests it.
    private static func watchPage(_ primaryInfo: [String: Any]) -> [String: Any] {
        let contents: [[String: Any]] = [["other": [:]], ["videoPrimaryInfoRenderer": primaryInfo]]
        return ["contents": ["twoColumnWatchNextResults": ["results": ["results": ["contents": contents]]]]]
    }

    @Test("The watch page's relative date wins; its date is the fallback; neither gives nil")
    func primaryInfo() throws {
        let api = InnerTubeAPI()
        let relative = api.parsePublishedDate(
            from: Self.watchPage([
                "relativeDateText": ["simpleText": "Streamed 2 days ago"], "dateText": ["simpleText": "Jan 1, 2020"],
            ]))
        let age = try #require(relative).timeIntervalSinceNow
        #expect(abs(age + 2 * 86_400) < 60)

        let dated = api.parsePublishedDate(from: Self.watchPage(["dateText": ["simpleText": "Jan 1, 2020"]]))
        #expect(dated == InnerTubeAPI.dateFromDateText("Jan 1, 2020"))

        let none = api.parsePublishedDate(from: ["contents": ["x": 1]])
        #expect(none == nil)
    }
}

@Suite("Video age on cards")
struct LocalizedAgeTests {
    @Test("The date gives the age; YouTube's text is the fallback, and nothing without one")
    func localizedAge() {
        let twoYearsAgo = Date(timeIntervalSinceNow: -2 * 365 * 86_400)
        func age(_ text: String?, _ date: Date?) -> String? {
            Video(id: "v", title: "", channelTitle: "", publishedAt: date, publishedTimeText: text).localizedAge
        }
        #expect(age("Streamed 2 years ago", twoYearsAgo) == VideoAge.label(publishedAt: twoYearsAgo))
        #expect(age("2 years ago", nil) == "2 years ago")
        #expect(age(nil, twoYearsAgo) == nil)
        #expect(age("", twoYearsAgo) == nil)
    }
}
