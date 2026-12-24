import Foundation
import Testing

@testable import SmartTubeCore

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
        shorts: [Video] = [],
        playlists: [PlaylistInfo] = [],
        isSignedIn: Bool = true,
        enabledRows: Set<HomeRowKind> = Set(HomeRowKind.allCases),
        historyPickIDs: Set<String> = []
    ) -> HomeFeedInput {
        HomeFeedInput(
            subscriptions: subscriptions, recommendations: recommendations, historyPickIDs: historyPickIDs,
            history: history, shorts: shorts, playlists: playlists, isSignedIn: isSignedIn,
            rows: HomeRowKind.allCases.filter(enabledRows.contains).map(HomeRowSource.builtIn))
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
                recommendations: (1...5).map { video("r\($0)") }))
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
                recommendations: [video("r1", channel: "sub"), video("r2")]))
        #expect(feed.featured.map(\.video.id) == ["s3", "r1", "r2"])
    }

    @Test("With the featured videos off, the videos they would show stay in their rows")
    func featuredOff() {
        var input = input(
            subscriptions: (1...3).map { video("s\($0)", channel: "sub") },
            recommendations: (1...3).map { video("r\($0)") })
        input.showFeatured = false
        let feed = HomeFeedComposer.compose(input)
        #expect(feed.featured.isEmpty)
        #expect(row(.subscriptions, in: feed)?.videos.map(\.id) == ["s1", "s2", "s3"])
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["r1", "r2", "r3"])
    }

    @Test("When one source runs short, the other fills the featured slots")
    func featuredFallback() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [video("s1", channel: "sub")],
                recommendations: (1...6).map { video("r\($0)") }))
        #expect(feed.featured.map(\.video.id) == ["s1", "r1", "r2", "r3", "r4"])
    }

    // MARK: - Rows

    @Test("Rows appear in their default order, Recommended last, and empty rows are hidden")
    func rowOrder() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: (1...8).map { video("s\($0)", channel: "sub") },
                recommendations: (1...8).map { video("r\($0)") },
                history: [video("h1", progress: 0.4)],
                shorts: [video("x1", short: true)],
                playlists: [PlaylistInfo(id: "PL1", title: "Mix")]))
        #expect(feed.rows.map(\.kind) == [.continueWatching, .subscriptions, .shorts, .playlists, .recommended])
    }

    @Test("Rows follow the viewer's order, and Recommended is only a grid as the last one")
    func viewersRowOrder() {
        var input = input(
            subscriptions: (1...8).map { video("s\($0)", channel: "sub") },
            recommendations: (1...8).map { video("r\($0)") })
        input.rows = [.builtIn(.recommended), .builtIn(.subscriptions)]
        let feed = HomeFeedComposer.compose(input)
        #expect(feed.rows.map(\.kind) == [.recommended, .subscriptions])
        #expect(feed.rows.map(\.isGrid) == [false, false])

        input.rows.reverse()
        #expect(HomeFeedComposer.compose(input).rows.map(\.isGrid) == [false, true])
    }

    @Test("Signed out, Recommended is the grid when only personal rows are below it")
    func gridAbovePersonalRows() {
        var input = input(recommendations: (1...8).map { video("r\($0)") }, isSignedIn: false)
        input.rows = [.builtIn(.recommended), .builtIn(.playlists)]
        #expect(HomeFeedComposer.compose(input).rows.map(\.isGrid) == [true])
    }

    @Test("Recommended above Subscriptions doesn't take its uploads")
    func recommendedOnTopLeavesUploads() {
        let uploads = (1...8).map { video("s\($0)", channel: "sub") }
        var input = input(subscriptions: uploads, recommendations: uploads + [video("r1"), video("r2")])
        input.showFeatured = false
        input.rows = [.builtIn(.recommended), .builtIn(.subscriptions)]
        let feed = HomeFeedComposer.compose(input)
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["r1", "r2"])
        #expect(row(.subscriptions, in: feed)?.videos.count == 8)
    }

    @Test("The viewer's own row shows all its videos but a blocked channel's, also ones shown elsewhere")
    func ownRowShowsEverything() {
        let own = HomeRowSource.channel(id: "sub", title: "Sub")
        let uploads = (1...8).map { video("s\($0)", channel: "sub") }
        var input = input(subscriptions: uploads)
        input.rows = [own, .builtIn(.subscriptions)]
        input.ownRowVideos = [own.id: uploads + [video("b1", channel: "blocked")]]
        input.filter = FeedFilter(blockedChannelIDs: ["blocked"])
        let feed = HomeFeedComposer.compose(input)
        #expect(feed.rows.map(\.source) == [own, .builtIn(.subscriptions)])
        #expect(feed.rows[0].videos.map(\.id) == ["s1", "s2", "s3", "s4", "s5", "s6", "s7", "s8"])
        #expect(feed.rows[1].videos.map(\.id) == ["s6", "s7", "s8"])
    }

    @Test("A video shows once: featured first, then the higher row")
    func dedupAcrossPage() {
        let shared = video("dup", channel: "sub")
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [shared] + (1...4).map { video("s\($0)", channel: "sub") },
                recommendations: [shared] + (1...8).map { video("r\($0)") }))
        let all = feed.featured.map(\.video.id) + feed.rows.flatMap { $0.videos.map(\.id) }
        #expect(all.count == Set(all).count)
        #expect(feed.featured.first?.video.id == "dup")
    }

    @Test("Videos picked for the watch history show under Recommended but aren't featured")
    func historyPicksNotFeatured() {
        let feed = HomeFeedComposer.compose(
            input(
                recommendations: ["r1", "h1", "r2", "h2", "r3"].map { video($0) },
                historyPickIDs: ["h1", "h2"]))
        #expect(feed.featured.map(\.video.id) == ["r1", "r2", "r3"])
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["h1", "h2"])
    }

    @Test("Finished videos are neither featured nor recommended")
    func finishedNotRecommended() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [video("s-done", channel: "sub", progress: 0.99), video("s1", channel: "sub")],
                recommendations: [video("r-done", progress: 0.95)] + (1...8).map { video("r\($0)") }
                    + [video("h-done", progress: 1)],
                historyPickIDs: ["h-done"]))
        let featured = feed.featured.map(\.video.id)
        let recommended = row(.recommended, in: feed)?.videos.map(\.id) ?? []
        #expect(featured == ["s1", "r1", "r2", "r3", "r4"])
        #expect(recommended == ["r5", "r6", "r7", "r8"])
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

    @Test("A minute or more of a long video counts as started even under 5 %")
    func continueWatchingLongVideo() {
        func long(_ id: String, minutesWatched: Double, duration: TimeInterval?) -> Video {
            var video = video(id, progress: minutesWatched * 60 / 11_158)
            video.duration = duration
            return video
        }
        let feed = HomeFeedComposer.compose(
            input(history: [
                long("five", minutesWatched: 5, duration: 11_158),
                long("seconds", minutesWatched: 0.5, duration: 11_158),
                long("unknownLength", minutesWatched: 5, duration: nil),
            ]))
        #expect(row(.continueWatching, in: feed)?.videos.map(\.id) == ["five"])
    }

    @Test("A long video started for a few minutes is no longer a new upload")
    func startedLongVideoNotFeatured() {
        var started = video("started", channel: "sub", progress: 0.02)
        started.duration = 3_600
        let feed = HomeFeedComposer.compose(input(subscriptions: [started], history: [started]))
        #expect(!feed.featured.map(\.video.id).contains("started"))
        #expect(row(.continueWatching, in: feed)?.videos.map(\.id) == ["started"])
    }

    @Test("A video started on this device isn't featured, although the feeds don't know it was", arguments: [0.5, 1])
    func startedHereNotFeatured(progress: Double) {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: [video("s1", channel: "sub"), video("s2", channel: "sub")],
                recommendations: [video("r1"), video("r2")],
                history: [
                    video("s1", progress: progress), video("r1", progress: progress), video("s2", progress: 0.01),
                ]))
        #expect(feed.featured.map(\.video.id) == ["s2", "r2"])
        #expect(row(.continueWatching, in: feed)?.videos.map(\.id) == (progress == 1 ? nil : ["s1", "r1"]))
    }

    private func recommended(_ id: String, daysOld: Double?) -> Video {
        var video = video(id)
        video.publishedAt = daysOld.map { Date(timeIntervalSinceNow: -$0 * 86_400) }
        return video
    }

    @Test("The age filter leaves only recent videos under Recommended, and doesn't touch the featured ones")
    func recommendedAgeFilter() {
        var input = input(
            recommendations: (1...5).map { recommended("featured\($0)", daysOld: 900) } + [
                recommended("new", daysOld: 29), recommended("old", daysOld: 30), recommended("undated", daysOld: nil),
            ])
        #expect(
            row(.recommended, in: HomeFeedComposer.compose(input))?.videos.map(\.id) == ["new", "old", "undated"])

        input.recommendedAge = .thirtyDays
        let feed = HomeFeedComposer.compose(input)
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["new"])
        #expect(feed.featured.count == 5)
    }

    @Test("An age no recommendation passes keeps the empty row: its header has the filter button")
    func recommendedAgeFilterKeepsRow() {
        var input = input(recommendations: (1...8).map { recommended("r\($0)", daysOld: 900) })
        input.recommendedAge = .sevenDays
        #expect(row(.recommended, in: HomeFeedComposer.compose(input))?.videos.isEmpty == true)

        input.rows.removeAll { $0 == .builtIn(.recommended) }
        #expect(row(.recommended, in: HomeFeedComposer.compose(input)) == nil)
    }

    @Test("A live video has no date but passes every age")
    func liveVideoPassesAge() {
        var live = video("live")
        live.isLive = true
        #expect(RecommendedAge.allCases.allSatisfy { $0.includes(live) })
    }

    @Test("Interleaving takes turns between the lists, each video once")
    func interleaving() {
        let lists = [["a1", "a2", "a3"], ["a1", "b1"], ["c1", "c2"]].map { $0.map { video($0) } }
        #expect(HomeFeedComposer.interleaved(lists).map(\.id) == ["a1", "b1", "c1", "a2", "c2", "a3"])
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
                ]))
        let order = feed.featured.map(\.video.id) + (row(.subscriptions, in: feed)?.videos.map(\.id) ?? [])
        #expect(order == ["new", "mid", "old", "undated"])
    }

    @Test("Shorts stay out of video rows and go to the Shorts row, the subscriptions' first")
    func shortsSeparate() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: (1...8).map { video("s\($0)", channel: "sub") } + [
                    video("ss", channel: "sub", short: true)
                ],
                shorts: [video("x1", short: true)]))
        #expect(row(.subscriptions, in: feed)?.videos.contains { $0.isShort } == false)
        #expect(row(.shorts, in: feed)?.videos.map(\.id) == ["ss", "x1"])
    }

    @Test("Disabled rows are hidden")
    func disabledRows() {
        let feed = HomeFeedComposer.compose(
            input(
                subscriptions: (1...6).map { video("s\($0)", channel: "sub") },
                shorts: [video("x1", short: true)],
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
                isSignedIn: false))
        #expect(feed.featured.map(\.video.id) == ["r1", "r2", "r3", "r4", "r5"])
        #expect(feed.rows.map(\.kind) == [.shorts, .recommended])
        #expect(row(.recommended, in: feed)?.videos.map(\.id) == ["r6", "r7"])
    }
}
