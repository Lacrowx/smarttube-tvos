import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - ChannelBannerParsingTests

@Suite("Channel banner parsing")
struct ChannelBannerParsingTests {

    @Test("pageHeaderViewModel: the widest banner source")
    func pageHeaderViewModel() {
        let header: [String: Any] = [
            "content": [
                "pageHeaderViewModel": [
                    "banner": [
                        "imageBannerViewModel": [
                            "image": [
                                "sources": [
                                    ["url": "https://yt3.example/small", "width": 1060],
                                    ["url": "https://yt3.example/wide", "width": 2560],
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let url = InnerTubeAPI.parseChannelBanner(header: header)
        #expect(url?.absoluteString == "https://yt3.example/wide")
    }

    @Test("c4TabbedHeaderRenderer: tvBanner before banner, protocol-relative URLs get https")
    func c4TabbedHeader() {
        let header: [String: Any] = [
            "banner": ["thumbnails": [["url": "https://yt3.example/banner", "width": 1060]]],
            "tvBanner": ["thumbnails": [["url": "//yt3.example/tv", "width": 2120]]],
        ]
        let url = InnerTubeAPI.parseChannelBanner(header: header)
        #expect(url?.absoluteString == "https://yt3.example/tv")
    }

    @Test("No banner in the header")
    func noBanner() {
        let url = InnerTubeAPI.parseChannelBanner(header: ["title": "Channel"])
        #expect(url == nil)
    }
}
