import Testing
import UIKit

@testable import SmartTubeTV

// MARK: - ThumbnailLoaderTests
//
// Thumbnails are decoded at the size a card shows them, not full size.

@Suite("Thumbnail loader")
struct ThumbnailLoaderTests {

    private func jpeg(width: CGFloat, height: CGFloat) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let image = renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return try #require(image.jpegData(compressionQuality: 0.8))
    }

    @Test("a large image is decoded to the longer side asked for, keeping its shape")
    func downsamples() throws {
        let image = try #require(ThumbnailLoader.downsample(try jpeg(width: 1280, height: 720), maxPixelSize: 480))
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        #expect(pixels.width == 480)
        #expect(pixels.height == 270)
    }

    @Test("a small image is not scaled up")
    func noUpscale() throws {
        let image = try #require(ThumbnailLoader.downsample(try jpeg(width: 320, height: 180), maxPixelSize: 480))
        #expect(image.size.width * image.scale == 320)
    }

    @Test("data that isn't an image gives no image")
    func notAnImage() {
        #expect(ThumbnailLoader.downsample(Data("not an image".utf8), maxPixelSize: 480) == nil)
    }

    @Test("each URL is tried once, in order")
    func uniqued() throws {
        let a = try #require(URL(string: "https://i.ytimg.com/vi/x/maxresdefault.jpg"))
        let b = try #require(URL(string: "https://i.ytimg.com/vi/x/hqdefault.jpg"))
        #expect([a, b, a, b].uniqued() == [a, b])
    }
}
