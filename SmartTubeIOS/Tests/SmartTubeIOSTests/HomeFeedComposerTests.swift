import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - HomeFeedComposerTests
//
// The tvOS Home screen: featured videos plus rows, built from the raw feeds by one pure function.

@Suite("Home feed composer")
struct HomeFeedComposerTests {

    // MARK: - Helpers

    private func video(
        _ id: String, channel: String = "other", short: Bool = false, progress: Double? = nil
    ) -> Video {
        Video(
            id: id, title: "Title \(id)", channelTitle: channel, channelId: channel, isShort: short,
            watchProgress: progress)
    }

    private func input(
        subscriptions: [Video] = [],
        recommendations: [Video] = [],
        history: [Video] = [],
        related: [HomeFeedInput.Related] = [],
        shorts: [Video] = [],
        playlists: [PlaylistInfo] = [],
        subscribedChannelIDs: Set<String> = [],
        isSignedIn: Bool = true,
        enabledRows: Set<HomeRowKind> = Set(HomeRowKind.allCases)
    ) -> HomeFeedInput {
        HomeFeedInput(
            subscriptions: subscriptions, recommendations: recommendations, history: history,
            related: related, shorts: shorts, playlists: playlists,
            subscribedChannelIDs: subscribedChannelIDs, isSignedIn: isSignedIn, enabledRows: enabledRows)
    }

    private func row(_ kind: HomeRowKind, in feed: HomeFeed) -> HomeRow? {
        feed.rows.first { $0.kind == kind }
    }

    // MARK: - Featured

    @Test("Featured alternates 3 new subscription uploads with the top 2 recommendations")
    func featuredMix() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: (1...5).map { video("s\($0)", channel: "sub") },
                recommendations: (1...5).map { video("r\($0)") },
                subscribedChannelIDs: ["sub"]))
        #expect(feed.featured.map(\.video.id) == ["s1", "r1", "s2", "r2", "s3"])
        #expect(
            feed.featured.map(\.source) == [.subscription, .recommended, .subscription, .recommended, .subscription])
    }

    @Test("Featured skips started uploads and Shorts")
    func featuredSkips() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [
                    video("s1", channel: "sub", progress: 0.5), video("s2", channel: "sub", short: true),
                    video("s3", channel: "sub"),
                ],
                recommendations: [video("r1", channel: "sub"), video("r2")],
                subscribedChannelIDs: ["sub"]))
        #expect(feed.featured.map(\.video.id) == ["s3", "r1", "r2"])
    }

    @Test("When one source runs short, the other fills the featured slots")
    func featuredFallback() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [video("s1", channel: "sub")],
                recommendations: (1...6).map { video("r\($0)") },
                subscribedChannelIDs: ["sub"]))
        #expect(feed.featured.map(\.video.id) == ["s1", "r1", "r2", "r3", "r4"])
    }

    // MARK: - Rows

    @Test("Rows appear in the fixed order, Recommended last, and empty rows are hidden")
    func rowOrder() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: (1...8).map { video("s\($0)", channel: "sub") },
                recommendations: (1...8).map { video("r\($0)") },
                history: [video("h1", progress: 0.4)],
                shorts: [video("x1", short: true)],
                playlists: [PlaylistInfo(id: "PL1", title: "Mix")],
                subscribedChannelIDs: ["sub"]))
        #expect(feed.rows.map(\.kind) == [.continueWatching, .subscriptions, .shorts, .playlists, .recommended])
    }

    @Test("A video shows once: featured first, then the higher row")
    func dedupAcrossPage() {
        let shared = video("dup", channel: "sub")
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [shared] + (1...4).map { video("s\($0)", channel: "sub") },
                recommendations: (1...4).map { video("r\($0)") },
                related: [HomeFeedInput.Related(source: video("h1"), videos: [video("r1"), video("n1")])],
                subscribedChannelIDs: ["sub"]))
        let all = feed.featured.map(\.video.id) + feed.rows.flatMap { $0.videos.map(\.id) }
        #expect(all.count == Set(all).count)
        #expect(feed.featured.first?.video.id == "dup")
        #expect(row(.becauseYouWatched, in: feed)?.videos.map(\.id) == ["n1"])
    }

    @Test("Recommended keeps subscribed channels, like YouTube's home; related rows drop them")
    func discoveryFilter() {
        let feed = HomeFeedComposer.compose(
            input(
                recommendations: [
                    video("a", channel: "sub"), video("b"), video("c"), video("d"), video("e"),
                    video("f"), video("g"),
                ],
                related: [
                    HomeFeedInput.Related(source: video("h1"), videos: [video("x", channel: "sub"), video("y")])
                ],
                subscribedChannelIDs: ["sub"]))
        let ids = feed.featured.map(\.video.id) + (row(.recommended, in: feed)?.videos.map(\.id) ?? [])
        #expect(ids.contains("a"))
        #expect(row(.becauseYouWatched, in: feed)?.videos.map(\.id) == ["y"])
    }

    @Test("Continue watching keeps only videos between 5 % and 95 % watched")
    func continueWatchingWindow() {
        let feed = HomeFeedComposer.compose(
            input(history: [
                video("none"), video("barely", progress: 0.02), video("half", progress: 0.5),
                video("done", progress: 0.97),
            ]))
        #expect(row(.continueWatching, in: feed)?.videos.map(\.id) == ["half"])
    }

    @Test("Because-you-watched rows are titled after their source video")
    func becauseYouWatchedTitle() {
        let feed = HomeFeedComposer.compose(
            input(related: [
                HomeFeedInput.Related(source: video("h1"), videos: [video("a")]),
                HomeFeedInput.Related(source: video("h2"), videos: [video("b")]),
            ]))
        let rows = feed.rows.filter { $0.kind == .becauseYouWatched }
        #expect(rows.map(\.title) == ["Because You Watched “Title h1”", "Because You Watched “Title h2”"])
        #expect(Set(rows.map(\.id)).count == 2)
    }

    @Test("A because-you-watched row holds two grid lines at most")
    func becauseYouWatchedLimit() {
        let feed = HomeFeedComposer.compose(
            input(related: [HomeFeedInput.Related(source: video("h1"), videos: (1...12).map { video("n\($0)") })]))
        #expect(row(.becauseYouWatched, in: feed)?.videos.count == HomeFeedComposer.becauseYouWatchedLimit)
    }

    @Test("Subscription uploads are newest first, whatever order the feed sent")
    func subscriptionsNewestFirst() {
        let now = Date()
        func upload(_ id: String, hoursAgo: Double?) -> Video {
            var v = video(id, channel: "sub")
            v.publishedAt = hoursAgo.map { now.addingTimeInterval(-$0 * 3600) }
            return v
        }
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [
                    upload("old", hoursAgo: 72), upload("undated", hoursAgo: nil), upload("new", hoursAgo: 4),
                    upload("mid", hoursAgo: 24),
                ],
                subscribedChannelIDs: ["sub"]))
        let order = feed.featured.map(\.video.id) + (row(.subscriptions, in: feed)?.videos.map(\.id) ?? [])
        #expect(order == ["new", "mid", "old", "undated"])
    }

    @Test("See All on a because-you-watched row lists the videos past the limit too")
    func becauseYouWatchedSeeAll() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [video("n2", channel: "sub")],
                related: [HomeFeedInput.Related(source: video("h1"), videos: (1...12).map { video("n\($0)") })],
                subscribedChannelIDs: ["sub"]))
        let row = row(.becauseYouWatched, in: feed)
        #expect(row?.videos.count == HomeFeedComposer.becauseYouWatchedLimit)
        // n2 is already on the page (featured), so Home skips it; See All shows the other 11 once.
        #expect(row?.allVideos.map(\.id) == (1...12).filter { $0 != 2 }.map { "n\($0)" })
        #expect(row?.relatedSourceID == "h1")
    }

    @Test("A hidden because-you-watched row stays off Home")
    func hiddenRelatedSource() {
        var input = input(related: [
            HomeFeedInput.Related(source: video("h1"), videos: [video("a")]),
            HomeFeedInput.Related(source: video("h2"), videos: [video("b")]),
        ])
        input.hiddenRelatedSources = ["h1"]
        let feed = HomeFeedComposer.compose(input)
        #expect(feed.rows.filter { $0.kind == .becauseYouWatched }.map(\.relatedSourceID) == ["h2"])
    }

    @Test("Related videos past the limit can still show under Recommended")
    func overflowStaysAvailable() {
        let feed = HomeFeedComposer.compose(
            input(
                recommendations: (1...5).map { video("r\($0)") } + [video("n12")],
                related: [HomeFeedInput.Related(source: video("h1"), videos: (1...12).map { video("n\($0)") })]))
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["n12"])
    }

    @Test("Shorts stay out of video rows and go to the Shorts row")
    func shortsSeparate() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: (1...8).map { video("s\($0)", channel: "sub") } + [
                    video("ss", channel: "sub", short: true)
                ],
                shorts: [video("x1", short: true)],
                subscribedChannelIDs: ["sub"]))
        #expect(row(.subscriptions, in: feed)?.videos.contains { $0.isShort } == false)
        #expect(row(.shorts, in: feed)?.videos.map(\.id) == ["x1", "ss"])
    }

    @Test("Disabled rows are hidden")
    func disabledRows() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: (1...6).map { video("s\($0)", channel: "sub") },
                shorts: [video("x1", short: true)],
                subscribedChannelIDs: ["sub"],
                enabledRows: [.subscriptions]))
        #expect(feed.rows.map(\.kind) == [.subscriptions])
    }

    @Test("Watch Later comes first in the playlists row")
    func watchLaterFirst() {
        let feed = HomeFeedComposer.compose(
            input(playlists: [PlaylistInfo(id: "PL1", title: "Mix"), PlaylistInfo(id: "WL", title: "Watch Later")]))
        #expect(row(.playlists, in: feed)?.playlists.map(\.id) == ["WL", "PL1"])
    }

    // MARK: - Signed out

    @Test("Signed out: no personal rows, recommendations unfiltered")
    func signedOut() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [video("s1", channel: "sub")],
                recommendations: (1...7).map { video("r\($0)", channel: "sub") },
                history: [video("h1", progress: 0.5)],
                shorts: [video("x1", short: true)],
                playlists: [PlaylistInfo(id: "WL", title: "Watch Later")],
                subscribedChannelIDs: ["sub"],
                isSignedIn: false))
        #expect(feed.featured.map(\.video.id) == ["r1", "r2", "r3", "r4", "r5"])
        #expect(feed.rows.map(\.kind) == [.shorts, .recommended])
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["r6", "r7"])
    }
}
