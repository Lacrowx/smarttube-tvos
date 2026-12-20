import ImageIO
import OSLog
import SmartTubeCore
import Synchronization
import UIKit

private let thumbnailLog = Logger(subsystem: appSubsystem, category: "Thumbnails")

// MARK: - ThumbnailLoader
//
// Loads the thumbnails of cards and the featured video. Each image is decoded once, downsampled
// to the pixel size it is shown at (ImageIO), and kept decoded in memory (`NSCache`); the
// downloads go through a shared `URLCache` large enough for a long feed. A card that asks for
// an image already loading waits for that load instead of starting another.

final class ThumbnailLoader: Sendable {
    static let shared = ThumbnailLoader()

    private static let memoryCacheBytes = 64 * 1024 * 1024
    private static let urlCacheMemoryBytes = 32 * 1024 * 1024
    private static let urlCacheDiskBytes = 256 * 1024 * 1024

    private let session: URLSession
    private let images: Mutex<NSCache<NSString, UIImage>>
    private let loads = Mutex<[String: Task<UIImage?, Never>]>([:])

    private init() {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(
            memoryCapacity: Self.urlCacheMemoryBytes, diskCapacity: Self.urlCacheDiskBytes,
            directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appending(path: "Thumbnails"))
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: configuration)
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = Self.memoryCacheBytes
        images = Mutex(cache)
    }

    /// The image of `url` at `maxPixelSize`, when it is already decoded.
    func cachedImage(_ url: URL, maxPixelSize: Int) -> UIImage? {
        let key = Self.key(url, maxPixelSize)
        return images.withLock { $0.object(forKey: key as NSString) }
    }

    /// The image of `url`, its longer side at most `maxPixelSize` pixels; nil when it can't be
    /// loaded (a missing size answers 404).
    func image(_ url: URL, maxPixelSize: Int) async -> UIImage? {
        if let cached = cachedImage(url, maxPixelSize: maxPixelSize) { return cached }
        let key = Self.key(url, maxPixelSize)
        let task = loads.withLock { loads in
            if let running = loads[key] { return running }
            let session = session
            let task = Task { await Self.load(url, maxPixelSize: maxPixelSize, session: session) }
            loads[key] = task
            return task
        }
        let image = await task.value
        loads.withLock { $0[key] = nil }
        if let image {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale) * 4
            images.withLock { $0.setObject(image, forKey: key as NSString, cost: cost) }
        }
        return image
    }

    /// The image file of `url` as downloaded, for system views that decode it themselves.
    func imageData(_ url: URL) async -> Data? {
        await Self.download(url, session: session)
    }

    private static func key(_ url: URL, _ maxPixelSize: Int) -> String {
        "\(maxPixelSize)|\(url.absoluteString)"
    }

    private static func load(_ url: URL, maxPixelSize: Int, session: URLSession) async -> UIImage? {
        await download(url, session: session).flatMap { downsample($0, maxPixelSize: maxPixelSize) }
    }

    private static func download(_ url: URL, session: URLSession) async -> Data? {
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
            return data
        } catch {
            if !(error is CancellationError) {
                thumbnailLog.debug("thumbnail failed: \(error.localizedDescription, privacy: .public)")
            }
            return nil
        }
    }

    /// Decodes `data` straight to at most `maxPixelSize` pixels, without decoding it full size.
    static func downsample(_ data: Data, maxPixelSize: Int) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let options =
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: image)
    }
}
