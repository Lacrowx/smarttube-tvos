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
    @ViewBuilder var placeholder: (_ failed: Bool) -> Placeholder

    @Environment(\.displayScale) private var displayScale
    /// The image loaded for `urls` (a card reused for another video must not show the old one).
    @State private var loaded: (urls: [URL], image: UIImage)?
    @State private var failedURLs: [URL]?

    private var maxPixelSize: Int { Int((maxPointSize * displayScale).rounded(.up)) }

    var body: some View {
        Color.clear
            .overlay {
                if let image = shownImage {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    placeholder(failedURLs == urls)
                }
            }
            .clipped()
            .task(id: urls) {
                guard cachedImage == nil else { return }
                for url in urls {
                    guard !Task.isCancelled else { return }
                    if let image = await ThumbnailLoader.shared.image(url, maxPixelSize: maxPixelSize) {
                        loaded = (urls, image)
                        return
                    }
                }
                if !Task.isCancelled { failedURLs = urls }
            }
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
}

extension Array where Element == URL {
    /// The URLs in order, each once.
    func uniqued() -> [URL] {
        var seen = Set<URL>()
        return filter { seen.insert($0).inserted }
    }
}
