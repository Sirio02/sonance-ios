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

    /// The thumbnail already cut in its frame, `pixels` a side: decoded and cut off the main actor, then a plain image.
    static func framed(file: String, cut: HandCut, pixels: Int) async -> UIImage? {
        let name: String = cut.cacheName(file)
        if let hit: UIImage = CoverCache.shared.image(file: name, pixels: pixels) { return hit }
        // A circle is cropped to the height of a wide photo: twice the pixels.
        let read: Int = cut.form == .circle ? pixels * 2 : pixels
        let made: UIImage? = await Task.detached(priority: .utility) { () -> UIImage? in
            guard let picture: CGImage = CoverImage.cgImage(file: file, pixels: read) else { return nil }
            return cut.image(picture, pixels: pixels).map { (image: CGImage) -> UIImage in UIImage(cgImage: image) }
        }.value
        if let made: UIImage = made { CoverCache.shared.store(made, file: name, pixels: pixels) }
        return made
    }

    private static func decode(file: String, pixels: Int) -> UIImage? {
        guard let image: CGImage = CoverImage.cgImage(file: file, pixels: pixels) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// A cover in its hand-cut square: the stored image when there is one, otherwise a pressed blank vinyl in the album
/// palette. Decorative (the text next to it names the item), so hidden from VoiceOver.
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
            CoverCache.shared.image(file: HandCut.cover(key: name, points: points).cacheName(name), pixels: pixels)
        }
        square
            .overlay {
                if let shown: UIImage = shown {
                    Image(uiImage: shown)
                        .resizable()
                } else {
                    BlankVinyl(palette: palette, cutTo: HandSquare(key: file, points: points))
                }
            }
            .accessibilityHidden(true)
            .task(id: LoadKey(file: file, pixels: pixels)) {
                guard let name: String = file else {
                    loaded = nil
                    loadedKey = nil
                    return
                }
                let key: LoadKey = LoadKey(file: name, pixels: pixels)
                let image: UIImage? = await CoverLoader.framed(
                    file: name, cut: HandCut.cover(key: name, points: points), pixels: pixels)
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

/// A pressed blank disc: vinyl of the house press, faint grooves, the label of its record (the theme accent without a
/// palette), on the theme's surface. Drawn in one `Canvas` pass.
struct BlankVinyl: View {
    let palette: PressingPalette?
    /// The square of a cover that is missing; nil = the whole rectangle, without a line.
    var cutTo: HandSquare? = nil
    @Environment(\.theme) private var theme

    var body: some View {
        let isLight: Bool = palette?.record.isLight ?? false
        let vinyl: OKLCH = palette?.disc ?? HousePress.blackBody
        let disc: Color = Color(vinyl)
        let grooves: Color = isLight ? Color(BrandColor.ink).opacity(0.14) : Color.white.opacity(0.07)
        let label: Color = palette.map { (value: PressingPalette) -> Color in
            Color(DiscLabelColors.make(for: value).ring)
        } ?? theme.accent
        let hole: Color = theme.surface
        let cut: HandSquare? = cutTo
        let rim: HandFrameLineShape? = cutTo.map { (square: HandSquare) -> HandFrameLineShape in
            HandFrameLineShape(line: .rim, variant: square.variant, points: square.points)
        }
        Canvas { (context: inout GraphicsContext, size: CGSize) in
            let side: CGFloat = min(size.width, size.height)
            let center: CGPoint = CGPoint(x: size.width / 2, y: size.height / 2)
            func circle(_ radius: CGFloat) -> Path {
                return Path(
                    ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }
            if let cut: HandSquare = cut, let rim: HandFrameLineShape = rim {
                let whole: CGRect = CGRect(origin: .zero, size: size)
                context.fill(cut.path(in: whole), with: .color(hole))
                context.fill(rim.path(in: whole), with: .color(Color(HandFrames.rimColor)))
            }
            let outer: CGFloat = side * 0.47
            context.fill(circle(outer), with: .color(disc))
            for fraction: CGFloat in [0.90, 0.78, 0.66, 0.54] {
                context.stroke(
                    circle(outer * fraction), with: .color(grooves),
                    lineWidth: max(side * 0.006, 0.5))
            }
            context.fill(circle(outer * 0.34), with: .color(label))
            context.fill(circle(outer * 0.05), with: .color(hole))
        }
        .background(cutTo == nil ? theme.surface : Color.clear)
        .accessibilityHidden(true)
    }
}
