import Foundation
import Testing

@testable import SmartTubeCore

@Suite("End screen")
struct EndScreenTests {

    private func card(
        _ style: EndCard.Style, id: String = UUID().uuidString, videoId: String? = nil, playlistId: String? = nil,
        startMs: Int = 100_000, endMs: Int = 120_000
    ) -> EndCard {
        EndCard(
            id: id, style: style, videoId: videoId, title: id, thumbnailURL: nil, left: 0, top: 0, width: 30,
            aspectRatio: 1.78, startMs: startMs, endMs: endMs, playlistId: playlistId)
    }

    // MARK: Which cards

    @Test("Links, channels and cards without a target are left out")
    func offeredCards() {
        let cards = [
            card(.subscribe, id: "subscribe"),
            card(.link, id: "link"),
            card(.video, id: "video", videoId: "v1"),
            card(.unknown, id: "website"),
            card(.playlist, id: "playlist", videoId: "v2", playlistId: "PL1"),
            card(.video, id: "no-target"),
            card(.channel, id: "channel"),
        ]
        #expect(EndScreen.offered(cards).map(\.id) == ["video", "playlist"])
    }

    @Test("A playlist card opens the playlist, not its first video")
    func targets() {
        #expect(EndScreen.target(of: card(.video, videoId: "v1")) == .video(id: "v1"))
        #expect(EndScreen.target(of: card(.playlist, videoId: "v2", playlistId: "PL1")) == .playlist(id: "PL1"))
        #expect(EndScreen.target(of: card(.link)) == nil)
    }

    @Test("The cards are offered from the end screen's start on, not before")
    func cardsAtTime() {
        let cards = [card(.video, videoId: "v1", startMs: 100_000), card(.video, videoId: "v2", startMs: 102_000)]
        #expect(EndScreen.cards(cards, at: 99.9).isEmpty)
        #expect(EndScreen.cards(cards, at: 100).count == 2)
        #expect(EndScreen.cards(cards, at: 500).count == 2)
        #expect(EndScreen.cards([card(.link, startMs: 0)], at: 500).isEmpty)
    }

    // MARK: Countdown ring

    private let ring = [EndScreenTestsCard.video(startMs: 200_000)]

    @Test("The ring is full at the end screen's start and runs down over the rest of the video")
    func ringRunsDownWithTheVideo() {
        let full = EndScreen.remainingFraction(
            of: ring, at: 200, duration: 210, upNextSeconds: 0, upNextLeft: nil)
        let half = EndScreen.remainingFraction(
            of: ring, at: 205, duration: 210, upNextSeconds: 0, upNextLeft: nil)
        let empty = EndScreen.remainingFraction(
            of: ring, at: 210, duration: 210, upNextSeconds: 0, upNextLeft: nil)
        #expect(full == 1)
        #expect(half == 0.5)
        #expect(empty == 0)
    }

    @Test("With autoplay the ring also counts the Up Next seconds, and ends when they run out")
    func ringIncludesUpNext() {
        // 10 s of video and 10 s of countdown.
        #expect(
            EndScreen.remainingFraction(of: ring, at: 205, duration: 210, upNextSeconds: 10, upNextLeft: nil) == 0.75)
        #expect(EndScreen.remainingFraction(of: ring, at: 210, duration: 210, upNextSeconds: 10, upNextLeft: 5) == 0.25)
        #expect(EndScreen.remainingFraction(of: ring, at: 210, duration: 210, upNextSeconds: 10, upNextLeft: 0) == 0)
    }

    @Test("Before the end screen the ring is full; without cards it's empty")
    func ringBounds() {
        #expect(EndScreen.remainingFraction(of: ring, at: 100, duration: 210, upNextSeconds: 0, upNextLeft: nil) == 1)
        #expect(EndScreen.remainingFraction(of: [], at: 205, duration: 210, upNextSeconds: 8, upNextLeft: nil) == 0)
    }

    // MARK: Watch page

    @Test("End cards are read out of the watch page's player response")
    func parsesWatchPage() throws {
        let page = """
            <html><script>var ytInitialPlayerResponse = {"videoDetails":{"title":"a } in a \\"title\\""},\
            "endscreen":{"endscreenRenderer":{"elements":[\
            {"endscreenElementRenderer":{"style":"PLAYLIST","id":"p","title":{"simpleText":"All of it"},\
            "metadata":{"simpleText":"12 videos"},"startMs":"241000","endMs":"261000","left":0.5,"top":0.1,\
            "width":0.3,"aspectRatio":1.78,\
            "endpoint":{"watchEndpoint":{"videoId":"first","playlistId":"PL1"}}}},\
            {"endscreenElementRenderer":{"style":"CHANNEL","id":"c","isSubscribe":true,\
            "title":{"simpleText":"Some {Channel}"},"startMs":"240000","endMs":"261000",\
            "endpoint":{"browseEndpoint":{"browseId":"UC1"}}}}\
            ]}},"other":1};</script></html>
            """
        let cards = InnerTubeAPI().parseEndCards(fromWatchPage: page)
        #expect(cards.map(\.id) == ["p", "c"])
        let playlist = try #require(cards.first)
        #expect(playlist.style == .playlist)
        #expect(playlist.playlistId == "PL1")
        #expect(playlist.videoId == "first")
        #expect(playlist.metadata == "12 videos")
        #expect(playlist.startMs == 241_000)
        #expect(cards.last?.title == "Some {Channel}")
    }

    @Test("A watch page without an end screen gives no cards")
    func watchPageWithoutEndScreen() {
        #expect(InnerTubeAPI().parseEndCards(fromWatchPage: "<html>no player response</html>").isEmpty)
        #expect(WatchPageJSON.object(after: #""endscreen":"#, in: #"{"endscreen":{"unclosed":"#) == nil)
    }

    // MARK: Setting

    @Test("End cards are on by default, also in settings saved before the setting existed")
    func settingIsOnByDefault() throws {
        #expect(AppSettings().endCardsEnabled)
        var json = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(AppSettings())) as? [String: Any])
        json.removeValue(forKey: "endCardsEnabled")
        let data = try JSONSerialization.data(withJSONObject: json)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).endCardsEnabled)
    }

    @Test("Turning end cards off survives a save and load")
    func settingSurvivesSaveAndLoad() throws {
        var settings = AppSettings()
        settings.endCardsEnabled = false
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).endCardsEnabled == false)
    }

    @Test("Cards cached before playlist IDs were kept still load")
    func decodesOlderCachedCards() throws {
        let json =
            #"[{"id":"a","style":"VIDEO","videoId":"v","title":"t","left":0,"top":0,"width":1,"#
            + #""aspectRatio":1,"startMs":1,"endMs":2}]"#
        let cards = try JSONDecoder().decode([EndCard].self, from: Data(json.utf8))
        #expect(cards.first?.playlistId == nil)
    }
}

private enum EndScreenTestsCard {
    static func video(startMs: Int) -> EndCard {
        EndCard(
            id: "v", style: .video, videoId: "v", title: "v", thumbnailURL: nil, left: 0, top: 0, width: 30,
            aspectRatio: 1.78, startMs: startMs, endMs: startMs + 10_000)
    }
}
