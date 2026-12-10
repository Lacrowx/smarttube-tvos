import Foundation
import Testing
import os

@testable import SmartTubeIOSCore

@Suite("Original titles")
struct OriginalTitlesTests {
    /// Counts the requests for each video and answers with `titles`.
    private final class Server: Sendable {
        let requests = OSAllocatedUnfairLock<[String]>(initialState: [])
        func title(for id: String) -> String? {
            requests.withLock { $0.append(id) }
            return ["aaaaaaaaaaa": "Vom Millionär ins Gefängnis"][id]
        }
    }

    private let file = FileManager.default.temporaryDirectory.appending(path: "titles-\(UUID().uuidString).json")

    @Test("The first load asks YouTube, the next ones don't")
    func loadsOnce() async {
        let server = Server()
        let titles = OriginalTitles(file: nil) { server.title(for: $0) }
        #expect(titles.cached("aaaaaaaaaaa") == nil)
        #expect(await titles.load("aaaaaaaaaaa") == "Vom Millionär ins Gefängnis")
        #expect(await titles.load("aaaaaaaaaaa") == "Vom Millionär ins Gefängnis")
        #expect(titles.cached("aaaaaaaaaaa") == "Vom Millionär ins Gefängnis")
        #expect(server.requests.withLock { $0 } == ["aaaaaaaaaaa"])
    }

    @Test("No title when YouTube gives none, and none asked for what isn't a video")
    func noTitle() async {
        let server = Server()
        let titles = OriginalTitles(file: nil) { server.title(for: $0) }
        #expect(await titles.load("bbbbbbbbbbb") == nil)
        #expect(await titles.load("WL") == nil)
        #expect(await titles.load("PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf") == nil)
        #expect(server.requests.withLock { $0 } == ["bbbbbbbbbbb"])
    }

    @Test("Saved titles are there at the next launch, for a week")
    func saves() async {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let first = OriginalTitles(file: file, now: start) { _ in "Titel" }
        _ = await first.load("aaaaaaaaaaa", now: start)
        first.save()
        let day = 24.0 * 3600
        #expect(OriginalTitles(file: file, now: start + 6 * day) { _ in nil }.cached("aaaaaaaaaaa") == "Titel")
        #expect(OriginalTitles(file: file, now: start + 8 * day) { _ in nil }.cached("aaaaaaaaaaa") == nil)
        try? FileManager.default.removeItem(at: file)
    }

    @Test("Reads the title out of YouTube's oEmbed answer")
    func parses() {
        #expect(
            OriginalTitles.title(fromOEmbed: Data(#"{"title":"Titel & mehr","author_name":"x"}"#.utf8))
                == "Titel & mehr")
        #expect(OriginalTitles.title(fromOEmbed: Data("Unauthorized".utf8)) == nil)
    }
}
