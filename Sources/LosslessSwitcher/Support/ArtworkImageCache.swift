import AppKit
import Foundation
import ImageIO

enum ArtworkImageCache {
    private static let thumbnailPixelSize = 520
    private static let cache = ArtworkMemoryCache()

    static func image(at url: URL?) -> NSImage? {
        guard let url else {
            return nil
        }

        let key = url as NSURL
        if let cachedImage = cache.image(for: key) {
            return cachedImage
        }

        guard let image = downsampledImage(at: url) ?? NSImage(contentsOf: url) else {
            return nil
        }

        cache.insert(image, for: key, cost: estimatedCost(of: image))
        return image
    }

    static func preload(at url: URL?) {
        _ = image(at: url)
    }

    private static func downsampledImage(at url: URL) -> NSImage? {
        let sourceOptions = [
            kCGImageSourceShouldCache: false
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else {
            return nil
        }

        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailPixelSize
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else {
            return nil
        }

        return NSImage(
            cgImage: image,
            size: NSSize(width: image.width, height: image.height)
        )
    }

    private static func estimatedCost(of image: NSImage) -> Int {
        guard let representation = image.representations.max(by: {
            $0.pixelsWide * $0.pixelsHigh < $1.pixelsWide * $1.pixelsHigh
        }) else {
            return 0
        }

        return representation.pixelsWide * representation.pixelsHigh * 4
    }
}

private final class ArtworkMemoryCache: @unchecked Sendable {
    private let storage: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 32
        cache.totalCostLimit = 40 * 1_024 * 1_024
        return cache
    }()

    func image(for key: NSURL) -> NSImage? {
        storage.object(forKey: key)
    }

    func insert(_ image: NSImage, for key: NSURL, cost: Int) {
        storage.setObject(image, forKey: key, cost: cost)
    }
}
