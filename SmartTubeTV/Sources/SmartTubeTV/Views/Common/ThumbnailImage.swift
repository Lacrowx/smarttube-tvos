import SmartTubeCore
import SwiftUI

// MARK: - ThumbnailImage
//
// A thumbnail that fills its frame (cropped), loaded through `ThumbnailLoader` at the size it is
// shown at. `urls` are tried in order until one loads (e.g. maxresdefault 404s for videos not
// uploaded in HD); `placeholder` shows until then (`failed`: none loaded).

struct ThumbnailImage<Placeholder: View>: View {
    let urls: [URL]
    /// The longer side the image is shown at, in points (with room for the focus lift).
    let maxPointSize: CGFloat
    /// The video whose DeArrow thumbnail replaces the image once it is there: DeArrow has none
    /// for most videos, and its server often can't make the frame.
    var deArrowVideoId: String?
    @ViewBuilder var placeholder: (_ failed: Bool) -> Placeholder

    @Environment(\.displayScale) private var displayScale
    /// The image loaded for `urls` (a card reused for another video must not show the old one).
    @State private var loaded: (urls: [URL], image: UIImage)?
    @State private var failedURLs: [URL]?
    @State private var community: (videoId: String, image: UIImage)?

    private var maxPixelSize: Int { Int((maxPointSize * displayScale).rounded(.up)) }

    var body: some View {
        Color.clear
            .overlay {
                if let image = communityImage ?? shownImage {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    placeholder(failedURLs == urls)
                }
            }
            .clipped()
            .task(id: urls) {
                // It may have arrived after `body` looked: without the state change the placeholder stayed.
                if let cachedImage {
                    loaded = (urls, cachedImage)
                    return
                }
                for url in urls {
                    guard !Task.isCancelled else { return }
                    if let image = await ThumbnailLoader.shared.image(url, maxPixelSize: maxPixelSize) {
                        loaded = (urls, image)
                        return
                    }
                }
                if !Task.isCancelled { failedURLs = urls }
            }
            .task(id: deArrowVideoId) {
                guard let videoId = deArrowVideoId,
                    let timestamp = await DeArrowService.shared.branding(for: videoId)?.thumbnailTimestamp,
                    let url = DeArrowService.thumbnailURL(videoId: videoId, timestamp: timestamp),
                    let image = await ThumbnailLoader.shared.image(url, maxPixelSize: maxPixelSize)
                else { return }
                community = (videoId, image)
            }
    }

    private var communityImage: UIImage? {
        guard let videoId = deArrowVideoId else { return nil }
        if let community, community.videoId == videoId { return community.image }
        guard let timestamp = DeArrowService.shared.cached(videoId)?.thumbnailTimestamp,
            let url = DeArrowService.thumbnailURL(videoId: videoId, timestamp: timestamp)
        else { return nil }
        return ThumbnailLoader.shared.cachedImage(url, maxPixelSize: maxPixelSize)
    }

    private var shownImage: UIImage? {
        if let loaded, loaded.urls == urls { return loaded.image }
        return cachedImage
    }

    /// An image already decoded for one of `urls`: shows at once, without a placeholder frame.
    private var cachedImage: UIImage? {
        for url in urls {
            if let image = ThumbnailLoader.shared.cachedImage(url, maxPixelSize: maxPixelSize) { return image }
        }
        return nil
    }
}

// MARK: - ThumbnailOptions

/// The settings a card's thumbnail and title follow, as plain values, so a card isn't redrawn
/// for every other setting that changes.
public struct ThumbnailOptions: Equatable, Sendable {
    /// Settings › High Resolution Thumbnails.
    public var highResolution = false
    /// Settings › DeArrow: community titles.
    public var deArrow = false
    /// Settings › DeArrow Thumbnails: community thumbnails as well.
    public var deArrowThumbnails = false

    public init() {}

    init(_ settings: AppSettings) {
        highResolution = settings.highResThumbnails
        deArrow = settings.deArrowEnabled
        deArrowThumbnails = settings.deArrowEnabled && settings.deArrowThumbnailsEnabled
    }

    /// `ThumbnailImage.deArrowVideoId` for `video`. A Short's frame is landscape, and a playlist
    /// has none.
    func deArrowVideoId(for video: Video) -> String? {
        deArrowThumbnails && !video.isShort && !video.isPlaylist ? video.id : nil
    }
}

extension Array where Element == URL {
    /// The URLs in order, each once.
    func uniqued() -> [URL] {
        var seen = Set<URL>()
        return filter { seen.insert($0).inserted }
    }
}
