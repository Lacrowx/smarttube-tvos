import Foundation
import Testing

@testable import SmartTubeCore

/// The first metadata row of a `lockupViewModel` names the channel, except on the channel's own
/// tabs. There it is whatever comes next: views, age, or when an upcoming video starts.
@Suite("Lockup: the first row is a channel name or it isn't")
struct LockupFirstRowTests {
    private func channelTitle(firstRow: [String]) throws -> String {
        let lockup: [String: Any] = [
            "rendererContext": [
                "commandContext": ["onTap": ["innertubeCommand": ["watchEndpoint": ["videoId": "lockupvideo"]]]]
            ],
            "metadata": [
                "lockupMetadataViewModel": [
                    "title": ["content": "Title"],
                    "metadata": [
                        "contentMetadataViewModel": [
                            "metadataRows": [["metadataParts": firstRow.map { ["text": ["content": $0]] }]]
                        ]
                    ],
                ]
            ],
        ]
        return try #require(InnerTubeAPI().parseLockupViewModel(lockup)).channelTitle
    }

    @Test(
        arguments: [
            ["365K views", "1 month ago"], ["No views", "5 minutes ago"], ["687 watching"],
            ["1 waiting", "Scheduled for 12/18/26, 10:00\u{202F}AM"],
            ["Scheduled for 12/18/26, 10:00\u{202F}PM"], ["Premieres 12/18/26, 10:00\u{202F}PM"],
        ])
    func countsAndDates(row: [String]) throws {
        #expect(try channelTitle(firstRow: row).isEmpty)
    }

    @Test(arguments: ["Blender", "Geo News and Geo Digital", "5 Minute Crafts", "Nature Views", "Premieres Daily"])
    func channelNames(name: String) throws {
        #expect(try channelTitle(firstRow: [name]) == name)
    }
}
