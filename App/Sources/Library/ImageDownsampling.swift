import CoreGraphics
import Foundation
import ImageIO

/// The one ImageIO downsampling call of the app (cover thumbnails in the lists, the palette thumbnail and the stored
/// cover at import): a thumbnail decoded straight from the source at no more than `maxPixelSize` pixels on its
/// longest side, rotated by the image's orientation.
enum ImageDownsampling {
    /// `cacheImmediately` decodes now (`kCGImageSourceShouldCacheImmediately`) instead of at first draw; leave it
    /// false when the image is only re-encoded.
    static func thumbnail(from source: CGImageSource, maxPixelSize: Int, cacheImmediately: Bool) -> CGImage? {
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        if cacheImmediately {
            options[kCGImageSourceShouldCacheImmediately] = true
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
