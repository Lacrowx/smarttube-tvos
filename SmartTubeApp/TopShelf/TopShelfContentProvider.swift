import SmartTubeCore
import TVServices
import os

private let topShelfLog = Logger(subsystem: appSubsystem, category: "TopShelf")

/// Shows what the app saved last (`TopShelfSnapshot`); picking a video opens it in the app.
final class TopShelfContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        // tvOS runs this extension as the Apple TV's primary user, whoever is using it, so in a build with
        // separate data per user (AppleTVUsers.xcconfig) everyone would see the primary user's videos.
        // Always false in other builds, whose users share their data.
        let hasSeveralUsers = TVUserManager().shouldStorePreferencesForCurrentUser
        topShelfLog.notice("loading; several users with their own data: \(hasSeveralUsers, privacy: .public)")
        guard !hasSeveralUsers else { return nil }
        // Without any rows, the system shows the app's Top Shelf image.
        guard let snapshot = TopShelfSnapshot.load(), !snapshot.rows.isEmpty else { return nil }
        let locale = Locale(identifier: snapshot.localeIdentifier)
        return TVTopShelfSectionedContent(sections: snapshot.rows.map { section($0, locale: locale) })
    }

    private func section(
        _ row: TopShelfSnapshot.Row, locale: Locale
    ) -> TVTopShelfItemCollection<TVTopShelfSectionedItem> {
        let section = TVTopShelfItemCollection(items: row.items.map { item($0, locale: locale) })
        section.title = row.title
        return section
    }

    private func item(_ video: TopShelfSnapshot.Item, locale: Locale) -> TVTopShelfSectionedItem {
        let item = TVTopShelfSectionedItem(identifier: video.videoID)
        item.title = video.label(locale: locale)
        item.imageShape = .hdtv
        item.setImageURL(video.imageURL, for: [.screenScale1x, .screenScale2x])
        if let progress = video.watchProgress { item.playbackProgress = progress }
        if let link = VideoLink.url(videoID: video.videoID) {
            item.displayAction = TVTopShelfAction(url: link)
            item.playAction = TVTopShelfAction(url: link)
        }
        return item
    }
}
