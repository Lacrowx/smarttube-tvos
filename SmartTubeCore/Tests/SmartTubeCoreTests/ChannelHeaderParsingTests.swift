import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Channel header parsing")
struct ChannelHeaderParsingTests {

    @Test("pageHeaderViewModel: subscribers from the metadata rows, the description from the page's metadata")
    func pageHeader() throws {
        let answer = """
            {"header": {"pageHeaderRenderer": {"pageTitle": "The subscriber", "content": {"pageHeaderViewModel": {
              "metadata": {"contentMetadataViewModel": {"metadataRows": [
                {"metadataParts": [{"text": {"content": "@thesubscriber"}}]},
                {"metadataParts": [{"text": {"content": "46.9M subscribers"}}, {"text": {"content": "1.7K videos"}}]}
              ]}}}}}},
             "metadata": {"channelMetadataRenderer": {"externalId": "UC1", "description": "About us"}}}
            """
        let json = try #require(try JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any])

        let (channel, _) = try InnerTubeAPI().parseChannel(from: json, channelId: "UC1")

        #expect(channel.subscriberCount == "46.9M subscribers")
        #expect(channel.description == "About us")
    }
}
