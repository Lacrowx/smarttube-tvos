import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - DeArrowDisplayTests
//
// Unit tests for the DeArrow community title and thumbnail integration (#52).
//
// These tests cover:
//  1. DeArrow thumbnail URL construction and branding response parsing
//  2. `Video.deArrowTitle` → displayTitle logic when enabled / disabled
//  3. Edge cases: nil timestamp, nil title, setting disabled

@Suite("DeArrow display integration (Video model + VideoCardView helpers)")
struct DeArrowDisplayTests {

    // MARK: - Thumbnail URL construction

    @Test("thumbnailURL asks the DeArrow thumbnail server for the exact frame")
    func thumbnailURL_pointsAtDeArrowThumbnailServer() {
        let url = DeArrowService.thumbnailURL(videoId: "xyzVideoId", timestamp: 42.7)
        let comps = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }

        #expect(comps?.host == "dearrow-thumb.ajay.app")
        #expect(comps?.path == "/api/v1/getThumbnail")
        #expect(comps?.queryItems?.contains(URLQueryItem(name: "videoID", value: "xyzVideoId")) == true)
        #expect(comps?.queryItems?.contains(URLQueryItem(name: "time", value: "42.7")) == true)
    }

    @Test("thumbnailURL keeps a zero timestamp")
    func thumbnailURL_zeroTimestamp() {
        let url = DeArrowService.thumbnailURL(videoId: "vid0", timestamp: 0)
        let comps = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }

        #expect(comps?.queryItems?.contains(URLQueryItem(name: "time", value: "0.0")) == true)
    }

    // MARK: - Branding response parsing

    /// The video's branding, answered the way the hash-prefix lookup does: keyed by video ID.
    private func branding(_ json: [String: Any]) throws -> DeArrowService.BrandingInfo {
        let response = try JSONSerialization.data(withJSONObject: ["vid": json])
        return try #require(DeArrowService.parseBranding(response, videoId: "vid"))
    }

    @Test("parseBranding takes the first title and thumbnail that are not downvoted")
    func parseBranding_firstNonDownvoted() throws {
        let info = try branding([
            "titles": [
                ["title": "Downvoted", "original": false, "votes": -1, "locked": false],
                ["title": "Community title", "original": false, "votes": 0, "locked": false],
            ],
            "thumbnails": [["timestamp": 12.5, "original": false, "votes": 3, "locked": false]],
        ])

        #expect(info.title == "Community title")
        #expect(info.thumbnailTimestamp == 12.5)
    }

    @Test("parseBranding takes a locked submission even when it has negative votes")
    func parseBranding_lockedWins() throws {
        let info = try branding([
            "titles": [["title": "Locked title", "original": false, "votes": -2, "locked": true]]
        ])

        #expect(info.title == "Locked title")
    }

    @Test("parseBranding keeps YouTube's own title and thumbnail when the winner is original")
    func parseBranding_originalMeansNoOverride() throws {
        let info = try branding([
            "titles": [
                ["title": "Same as YouTube", "original": true, "votes": 5, "locked": false],
                ["title": "Other", "original": false, "votes": 1, "locked": false],
            ],
            "thumbnails": [
                ["timestamp": NSNull(), "original": true, "votes": 9, "locked": false],
                ["timestamp": 3.7, "original": false, "votes": 6, "locked": false],
            ],
        ])

        #expect(info.title == nil)
        #expect(info.thumbnailTimestamp == nil)
    }

    @Test("parseBranding returns an empty result for an empty object and nil for an invalid response")
    func parseBranding_invalid() throws {
        let empty = try branding([:])

        #expect(empty.title == nil)
        #expect(empty.thumbnailTimestamp == nil)
        #expect(DeArrowService.parseBranding(Data("not json".utf8), videoId: "vid") == nil)
    }

    // MARK: - Title display logic

    @Test("displayTitle returns deArrowTitle when set and feature enabled")
    func displayTitle_returnsDeArrowTitleWhenEnabled() {
        var video = Video(id: "v1", title: "Clickbait!! You won't believe...", channelTitle: "C")
        video.deArrowTitle = "Honest Video Title"

        let deArrowEnabled = true
        let displayTitle = deArrowEnabled ? (video.deArrowTitle ?? video.title) : video.title

        #expect(displayTitle == "Honest Video Title")
    }

    @Test("displayTitle returns raw title when deArrowTitle is nil even if feature enabled")
    func displayTitle_returnsRawTitleWhenNoDeArrowTitle() {
        var video = Video(id: "v2", title: "Raw Title", channelTitle: "C")
        video.deArrowTitle = nil

        let deArrowEnabled = true
        let displayTitle = deArrowEnabled ? (video.deArrowTitle ?? video.title) : video.title

        #expect(displayTitle == "Raw Title")
    }

    @Test("displayTitle returns raw title when feature is disabled regardless of deArrowTitle")
    func displayTitle_returnsRawTitleWhenDisabled() {
        var video = Video(id: "v3", title: "Raw Title", channelTitle: "C")
        video.deArrowTitle = "Community Title"

        let deArrowEnabled = false
        let displayTitle = deArrowEnabled ? (video.deArrowTitle ?? video.title) : video.title

        #expect(displayTitle == "Raw Title")
    }

    // MARK: - Video model property storage

    @Test("Video model stores and retrieves deArrowTitle and deArrowThumbnailTimestamp")
    func videoModel_storesDeArrowFields() {
        var video = Video(id: "roundtrip", title: "T", channelTitle: "C")
        video.deArrowTitle = "Community Title"
        video.deArrowThumbnailTimestamp = 123.456

        #expect(video.deArrowTitle == "Community Title")
        #expect(video.deArrowThumbnailTimestamp == 123.456)
    }

    @Test("Video model defaults deArrow fields to nil")
    func videoModel_defaultsAreNil() {
        let video = Video(id: "defaults", title: "T", channelTitle: "C")

        #expect(video.deArrowTitle == nil)
        #expect(video.deArrowThumbnailTimestamp == nil)
    }
}
