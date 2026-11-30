//
//  ThemeAssetCache.swift
//  Docky
//
//  Decoded theme images (backgrounds, indicators, separators, hover art)
//  keyed by file URL. SwiftUI bodies used to call `NSImage(contentsOf:)`
//  directly, so every magnification frame re-read and re-decoded the same
//  PNGs from disk. That cost CPU, churned memory, and made themed docks
//  flash on hover. Entries are evicted by byte cost and flushed whenever
//  the active theme changes.
//

import AppKit
import ImageIO

final class ThemeAssetCache {
    static let shared = ThemeAssetCache()

    private let cache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    /// Theme art is drawn at dock scale; anything bigger is downsampled
    /// at decode time instead of keeping the full bitmap resident.
    private let maxPixelDimension = 1024

    private init() {}

    func image(at url: URL) -> NSImage? {
        if let cached = cache.object(forKey: url as NSURL) {
            return cached
        }
        guard let (image, cost) = decode(url) else { return nil }
        cache.setObject(image, forKey: url as NSURL, cost: cost)
        return image
    }

    func removeAll() {
        cache.removeAllObjects()
    }

    private func decode(_ url: URL) -> (NSImage, Int)? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) else {
            return nil
        }
        // Vector / multi-representation files (PDF, ICNS) keep AppKit's
        // own loader so they still render crisply at every size.
        let type = CGImageSourceGetType(source) as String?
        if type == "com.adobe.pdf" || type == "com.apple.icns" || CGImageSourceGetCount(source) > 1 {
            guard let image = NSImage(contentsOf: url) else { return nil }
            return (image, 256 * 1024)
        }

        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else {
            guard let image = NSImage(contentsOf: url) else { return nil }
            return (image, 256 * 1024)
        }

        let cgImage: CGImage?
        if max(width, height) > maxPixelDimension {
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelDimension,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
        } else {
            cgImage = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            )
        }
        guard let cgImage else { return nil }

        // Keep the original point size so nine-slice/stretch math that
        // reads `image.size` is unchanged by downsampling.
        let image = NSImage(cgImage: cgImage, size: CGSize(width: width, height: height))
        return (image, cgImage.bytesPerRow * cgImage.height)
    }
}
