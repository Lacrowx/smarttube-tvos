import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - SearchFilterTests
//
// Tests the SearchFilter model that directly drives the search filter sheet UI:
//   • Each option cell shows its .label string
//   • Active filters produce a non-nil encodedParams() sent with the request

@Suite("Search Filter UI")
struct SearchFilterTests {

    // MARK: Params encoding (sent with search request)

    @Test("Default filter encodes to nil — no extra param sent")
    func defaultFilterEncodesNil() {
        #expect(SearchFilter.default.encodedParams() == nil)
    }

    @Test("Active filter encodes to a non-nil, non-empty string")
    func activeFilterEncodesParams() {
        var filter = SearchFilter()
        filter.sortOrder = .viewCount
        let params = filter.encodedParams()
        #expect(params != nil)
        #expect(params?.isEmpty == false)
    }

    @Test("Two different filters produce different encoded params")
    func distinctFiltersProduceDifferentParams() {
        var f1 = SearchFilter()
        f1.sortOrder = .viewCount

        var f2 = SearchFilter()
        f2.duration = .long

        #expect(f1.encodedParams() != f2.encodedParams())
    }

    // MARK: Display labels (shown in filter sheet cells)

    @Test("All SortOrder options have non-empty labels")
    func sortOrderLabels() {
        for option in SearchFilter.SortOrder.allCases {
            #expect(!option.label.isEmpty, "SortOrder.\(option) has an empty label")
        }
    }

    @Test("All UploadDate options have non-empty labels")
    func uploadDateLabels() {
        for option in SearchFilter.UploadDate.allCases {
            #expect(!option.label.isEmpty, "UploadDate.\(option) has an empty label")
        }
    }

    @Test("All VideoType options have non-empty labels")
    func videoTypeLabels() {
        for option in SearchFilter.VideoType.allCases {
            #expect(!option.label.isEmpty, "VideoType.\(option) has an empty label")
        }
    }

    @Test("All Duration options have non-empty labels")
    func durationLabels() {
        for option in SearchFilter.Duration.allCases {
            #expect(!option.label.isEmpty, "Duration.\(option) has an empty label")
        }
    }
}

// MARK: - SearchFilterCombinedParamsTests

@Suite("Search Filter Combined Params")
struct SearchFilterCombinedParamsTests {

    @Test("Setting all fields produces non-nil params")
    func allFieldsSetProducesParams() {
        var filter = SearchFilter()
        filter.sortOrder = .viewCount
        filter.uploadDate = .thisWeek
        filter.type = .video
        filter.duration = .long
        #expect(filter.encodedParams() != nil)
    }

    @Test("Encoded params are valid base64")
    func encodedParamsAreBase64() throws {
        var filter = SearchFilter()
        filter.sortOrder = .viewCount
        let params = try #require(filter.encodedParams())
        let data = Data(base64Encoded: params, options: .ignoreUnknownCharacters)
        #expect(data != nil, "encodedParams() must produce a valid base64 string")
    }

    @Test("Only uploadDate set changes params relative to default")
    func uploadDateOnlyChangesParams() {
        var filter = SearchFilter()
        filter.uploadDate = .today
        #expect(filter.encodedParams() != SearchFilter.default.encodedParams())
    }

    @Test("Only duration set produces non-nil params")
    func durationOnlyProducesParams() {
        var filter = SearchFilter()
        filter.duration = .short
        #expect(filter.encodedParams() != nil)
    }

    @Test("Only type set produces non-nil params")
    func typeOnlyProducesParams() {
        var filter = SearchFilter()
        filter.type = .channel
        #expect(filter.encodedParams() != nil)
    }

    @Test("Each non-default SortOrder produces different params")
    func sortOrdersProduceDifferentParams() {
        let nonDefault = SearchFilter.SortOrder.allCases.filter { $0 != .relevance }
        var seen: Set<String> = []
        for order in nonDefault {
            var filter = SearchFilter()
            filter.sortOrder = order
            if let p = filter.encodedParams() {
                seen.insert(p)
            }
        }
        #expect(seen.count == nonDefault.count, "Each sort order should produce unique params")
    }
}

// MARK: - SearchFilterYouTubeParamsTests

/// The params YouTube's own search filter menu sends (WEB, 2026-12). The older duration values
/// came back empty or with the wrong lengths.
@Suite("Search Filter matches YouTube's filter menu")
struct SearchFilterYouTubeParamsTests {

    @Test(
        "Each duration encodes as YouTube's own",
        arguments: [
            (SearchFilter.Duration.short, "EgIYBA=="),
            (.medium, "EgIYBQ=="),
            (.long, "EgIYAg=="),
        ])
    func durationParams(duration: SearchFilter.Duration, params: String) {
        #expect(SearchFilter(duration: duration).encodedParams() == params)
    }

    @Test(
        "Each type encodes as YouTube's own",
        arguments: [
            (SearchFilter.VideoType.video, "EgIQAQ=="),
            (.shorts, "EgIQCQ=="),
            (.channel, "EgIQAg=="),
            (.playlist, "EgIQAw=="),
            (.movie, "EgIQBA=="),
            (.live, "EgJAAQ=="),
        ])
    func typeParams(type: SearchFilter.VideoType, params: String) {
        #expect(SearchFilter(type: type).encodedParams() == params)
    }

    @Test("Sorting offers only what YouTube still sorts by")
    func sortOrders() {
        #expect(SearchFilter.SortOrder.allCases == [.relevance, .viewCount])
        #expect(SearchFilter(sortOrder: .viewCount).encodedParams() == "CAM=")
    }

    @Test("Upload date and duration together encode as YouTube's own")
    func combinedParams() {
        #expect(SearchFilter(uploadDate: .today, duration: .long).encodedParams() == "EgQIAhgC")
    }
}
