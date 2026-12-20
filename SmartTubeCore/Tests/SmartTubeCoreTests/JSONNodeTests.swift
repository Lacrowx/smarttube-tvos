import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Reading a YouTube answer without casts")
struct JSONNodeTests {
    /// As the app gets it: decoded from JSON.
    private func node(_ json: String) throws -> JSONNode {
        JSONNode(try JSONSerialization.jsonObject(with: Data(json.utf8)))
    }

    @Test("a path reaches any depth, and reads as nil below a missing key or another type")
    func paths() throws {
        let answer = try node(#"{"a": {"b": {"c": "found"}}, "text": "x", "list": [1]}"#)

        #expect(answer["a", "b", "c"].string == "found")
        #expect(answer["a", "missing", "c"].string == nil)
        #expect(answer["text", "b"].string == nil)
        #expect(answer["list", "b"].list.isEmpty)
        #expect(answer["a", "b"].exists)
        #expect(!answer["a", "x"].exists)
    }

    @Test("a value of another type reads as nil")
    func types() throws {
        let answer = try node(#"{"string": "7", "int": 7, "double": 1.5, "bool": true, "null": null}"#)

        #expect(answer["string"].int == nil)
        #expect(answer["int"].int == 7)
        #expect(answer["int"].double == 7)
        #expect(answer["int"].string == nil)
        #expect(answer["double"].double == 1.5)
        #expect(answer["bool"].bool == true)
        #expect(answer["null"].string == nil)
        #expect(answer["null"].object == nil)
    }

    @Test("the largest image, with the scheme YouTube leaves out")
    func imageWithoutScheme() throws {
        let sizes = try node(#"[{"url": "//yt3.example/s"}, {"url": "//yt3.example/l"}]"#)
        #expect(sizes.lastImageURL?.absoluteString == "https://yt3.example/l")
    }

    @Test("a text is its simpleText or its joined runs; a view model has a content")
    func texts() throws {
        #expect(try node(#"{"simpleText": "a"}"#).text == "a")
        #expect(try node(#"{"runs": [{"text": "a"}, {"bold": true}, {"text": "b"}]}"#).text == "ab")
        #expect(try node(#"{"content": "a"}"#).text == nil)
        #expect(try node(#"{"content": "a"}"#).content == "a")
        #expect(try node(#"{"simpleText": "a"}"#).content == "a")
    }

    @Test("the name of one channel in an author line of several")
    func authorLine() throws {
        let line = try node(
            #"""
            {"runs": [
                {"text": "A", "navigationEndpoint": {"browseEndpoint": {"browseId": "UCa"}}},
                {"text": " and "},
                {"text": "B", "navigationEndpoint": {"browseEndpoint": {"browseId": "UCb"}}}
            ]}
            """#)

        #expect(line.text(ofChannel: "UCb") == "B")
        #expect(line.text(ofChannel: "UCc") == "A and B")
        #expect(line.bylineChannelId == "UCa")
    }

    @Test("images: the last is the largest, and portrait needs a width")
    func images() throws {
        let images = try node(
            #"[{"url": "https://a", "width": 9, "height": 16}, {"url": "https://b", "width": 16, "height": 9}]"#)

        #expect(images.lastImageURL?.absoluteString == "https://b")
        #expect(images.hasPortraitImage)
        #expect(try !node(#"[{"url": "https://a", "height": 16}]"#).hasPortraitImage)
    }

    @Test("a search finds the outermost match and can skip what is inside it")
    func search() throws {
        let answer = try node(#"{"list": [{"id": "outer", "inner": {"id": "inner"}}]}"#)

        #expect(answer.find { $0["id"].string } == "outer")
        #expect(answer.find { $0["missing"].string } == nil)
        var ids: [String] = []
        answer.forEachObject { object in
            guard let id = object["id"].string else { return true }
            ids.append(id)
            return false
        }
        #expect(ids == ["outer"])
    }
}
