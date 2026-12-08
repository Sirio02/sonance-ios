import ImageIO
import SonanceCore
import SwiftUI
import UIKit

/// Decoded cover thumbnails (ADR 0032 #5): ImageIO downsampling at the displayed pixel size, off the main actor,
/// kept in an `NSCache` keyed by file name + pixel size (cost = bytes, ~24 MB).
final class CoverCache: @unchecked Sendable {
    // `@unchecked Sendable`: the only state is an `NSCache`, which is documented as thread-safe.
    static let shared: CoverCache = CoverCache()
    private let cache: NSCache<NSString, UIImage> = NSCache<NSString, UIImage>()

    private init() {
        cache.totalCostLimit = 24 * 1024 * 1024
    }

    private static func key(_ file: String, _ pixels: Int) -> NSString {
        return "\(file)|\(pixels)" as NSString
    }

    func image(file: String, pixels: Int) -> UIImage? {
        return cache.object(forKey: CoverCache.key(file, pixels))
    }

    func store(_ image: UIImage, file: String, pixels: Int) {
        let cost: Int = (image.cgImage.map { (cg: CGImage) -> Int in cg.bytesPerRow * cg.height }) ?? pixels * pixels * 4
        cache.setObject(image, forKey: CoverCache.key(file, pixels), cost: cost)
    }
}

enum CoverLoader {
    /// `Covers/` of the real library; resolved once.
    private static let layout: LibraryLayout? = try? LibraryLayout.standard()

    /// The cached thumbnail, or decodes it off the main actor. Nil when the file is missing or unreadable.
    static func thumbnail(file: String, pixels: Int) async -> UIImage? {
        if let hit: UIImage = CoverCache.shared.image(file: file, pixels: pixels) { return hit }
        let decoded: UIImage? = await Task.detached(priority: .utility) { () -> UIImage? in
            return CoverLoader.decode(file: file, pixels: pixels)
        }.value
        if let decoded: UIImage = decoded {
            CoverCache.shared.store(decoded, file: file, pixels: pixels)
        }
        return decoded
    }

    private static func decode(file: String, pixels: Int) -> UIImage? {
        guard let layout: LibraryLayout = layout else { return nil }
        let url: URL = layout.coverURL(fileName: file)
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source: CGImageSource = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        guard let image: CGImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }
}

/// A cover: the stored image when there is one, otherwise a pressed blank vinyl in the album palette. Decorative
/// (the text next to it names the item), so hidden from VoiceOver.
struct CoverThumbnail: View {
    let file: String?
    let palette: PressingPalette?
    /// Points the thumbnail is decoded for (its displayed size).
    let points: CGFloat
    /// True: fills the width it is given as a square (grid tiles); false: exactly `points` wide.
    let flexible: Bool

    @Environment(\.displayScale) private var displayScale
    @Environment(\.theme) private var theme
    @State private var loaded: UIImage? = nil
    /// The key `loaded` was decoded for: an image of another file or size is never shown.
    @State private var loadedKey: LoadKey? = nil

    init(file: String?, palette: PressingPalette? = nil, points: CGFloat, flexible: Bool = false) {
        self.file = file
        self.palette = palette
        self.points = points
        self.flexible = flexible
    }

    private var pixels: Int {
        return max(Int((points * displayScale).rounded(.up)), 32)
    }

    private struct LoadKey: Hashable {
        let file: String?
        let pixels: Int
    }

    var body: some View {
        let current: LoadKey = LoadKey(file: file, pixels: pixels)
        let shown: UIImage? = (loadedKey == current ? loaded : nil) ?? file.flatMap { (name: String) -> UIImage? in
            CoverCache.shared.image(file: name, pixels: pixels)
        }
        square
            .overlay {
                if let shown: UIImage = shown {
                    Image(uiImage: shown)
                        .resizable()
                        .scaledToFill()
                } else {
                    BlankVinyl(palette: palette)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: max(points * 0.06, 3), style: .continuous))
            .accessibilityHidden(true)
            .task(id: LoadKey(file: file, pixels: pixels)) {
                guard let name: String = file else {
                    loaded = nil
                    loadedKey = nil
                    return
                }
                let key: LoadKey = LoadKey(file: name, pixels: pixels)
                let image: UIImage? = await CoverLoader.thumbnail(file: name, pixels: pixels)
                if !Task.isCancelled {
                    loaded = image
                    loadedKey = key
                }
            }
    }

    @ViewBuilder private var square: some View {
        if flexible {
            Color.clear.aspectRatio(1, contentMode: .fit)
        } else {
            Color.clear.frame(width: points, height: points)
        }
    }
}

/// A pressed blank disc: dark vinyl, faint grooves, a label in the palette's colour (the theme accent without a
/// palette), on the theme's surface. Drawn in one `Canvas` pass.
struct BlankVinyl: View {
    let palette: PressingPalette?
    @Environment(\.theme) private var theme

    var body: some View {
        let disc: Color = palette.flatMap { (value: PressingPalette) -> Color? in
            value.kind == .pressing ? Color(value.disc) : nil
        } ?? Color(.sRGB, red: 0.07, green: 0.07, blue: 0.08, opacity: 1)
        let label: Color = palette.flatMap { (value: PressingPalette) -> Color? in
            (value.accents.first ?? value.dominant).map { (token: OKLCH) -> Color in Color(token) }
        } ?? theme.accent
        let hole: Color = theme.surface
        Canvas { (context: inout GraphicsContext, size: CGSize) in
            let side: CGFloat = min(size.width, size.height)
            let center: CGPoint = CGPoint(x: size.width / 2, y: size.height / 2)
            func circle(_ radius: CGFloat) -> Path {
                return Path(
                    ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }
            let outer: CGFloat = side * 0.47
            context.fill(circle(outer), with: .color(disc))
            for fraction: CGFloat in [0.90, 0.78, 0.66, 0.54] {
                context.stroke(
                    circle(outer * fraction), with: .color(Color.white.opacity(0.07)),
                    lineWidth: max(side * 0.006, 0.5))
            }
            context.fill(circle(outer * 0.34), with: .color(label))
            context.fill(circle(outer * 0.05), with: .color(hole))
        }
        .background(theme.surface)
        .accessibilityHidden(true)
    }
}
