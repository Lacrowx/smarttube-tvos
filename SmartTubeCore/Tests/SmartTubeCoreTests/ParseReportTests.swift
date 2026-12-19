import Foundation
import Testing

@testable import SmartTubeCore

@Suite("What the app understands of an answer")
struct ParseReportTests {
    private func report(_ items: String) throws -> ParseReport {
        ParseReport(of: JSONNode(try JSONSerialization.jsonObject(with: Data(#"{"items": [\#(items)]}"#.utf8))))
    }

    private let image = #""thumbnail": {"thumbnails": [{"url": "https://i/1"}]}"#
    private let title = #""title": {"simpleText": "T"}"#

    @Test("items are counted by renderer, and dropped ones with the reason")
    func counts() throws {
        let report = try report(
            """
            {"videoRenderer": {"videoId": "a", \(title), \(image)}},
            {"richItemRenderer": {"content": {"videoRenderer": {"videoId": "b", \(title), \(image)}}}},
            {"tileRenderer": {"contentType": "TILE_CONTENT_TYPE_CHANNEL"}},
            {"adSlotRenderer": {"videoRenderer": {"videoId": "ad"}}}
            """)

        #expect(
            report.description
                == "found: videoRenderer 2; dropped: adSlotRenderer (ad) 1, tileRenderer (TILE_CONTENT_TYPE_CHANNEL) 1")
        #expect(report.notUnderstood == nil)
    }

    @Test("a card the app doesn't know: the innermost list element with a video and a picture")
    func unknown() throws {
        let report = try report(
            """
            {"shelfRenderer": {"items": [{"newCardViewModel": {"watchEndpoint": {"videoId": "a"}, \(image)}}]}},
            {"buttonRenderer": {"watchEndpoint": {"videoId": "b"}}},
            {"endScreenVideoRenderer": {"videoId": "c", \(image)}},
            {"macroMarkersListItemRenderer": {"onTap": {"watchEndpoint": {"videoId": "d"}}, \(image)}}
            """)

        #expect(report.unknown == ["newCardViewModel": 1])
        #expect(report.notUnderstood == "unknown: newCardViewModel")
    }

    @Test("links in a video's description and in a community post are no cards")
    func besideTheFeed() throws {
        let link = #""onTap": {"watchEndpoint": {"videoId": "a"}}"#
        let report = try report(
            """
            {"engagementPanelSectionListRenderer": {"content": {"structuredDescriptionContentRenderer": {"items": [
                {"videoDescriptionHeaderRenderer": {\(image)}},
                {"expandableVideoDescriptionBodyRenderer": {\(link), \(image)}}
            ]}}}},
            {"shelfRenderer": {"content": {"items": [{"postRenderer": {\(link), \(image)}}]}}}
            """)

        #expect(report.notUnderstood == nil)
    }

    @Test("a field is missed when no item of the renderer has it")
    func missedField() throws {
        let one = #"{"videoRenderer": {"videoId": "a", \#(title)}}"#
        let other = #"{"videoRenderer": {"videoId": "b", \#(title), \#(image)}}"#

        #expect(try report(one).notUnderstood == "without thumbnail: videoRenderer")
        #expect(try report("\(one), \(other)").notUnderstood == nil)
    }
}
