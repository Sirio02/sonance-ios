import CoreGraphics
import SonanceCore
import SwiftUI
import Synchronization
import UIKit

/// The frames of SonanceCore in their unit box, each built the first time it is drawn: `Shape.path(in:)` runs on any
/// thread, so the tables have a lock.
enum HandFramePaths {
    private struct OutlineKey: Hashable, Sendable {
        let form: HandFrameForm
        let variant: Int
        let scale: HandFrameScale
    }

    private struct LineKey: Hashable, Sendable {
        let line: HandFrameLine
        let variant: Int
        let points: Int
    }

    static let box: CGSize = CGSize(width: 1, height: 1)
    private static let outlines: Mutex<[OutlineKey: Path]> = Mutex<[OutlineKey: Path]>([:])
    private static let lines: Mutex<[LineKey: Path]> = Mutex<[LineKey: Path]>([:])

    static func outline(_ form: HandFrameForm, variant: Int, scale: HandFrameScale) -> Path {
        let key: OutlineKey = OutlineKey(form: form, variant: variant, scale: scale)
        let found: Path? = outlines.withLock { (table: inout [OutlineKey: Path]) -> Path? in table[key] }
        if let found: Path = found { return found }
        let made: Path = Path(handOutline: [HandFrames.outline(form, variant: variant, scale: scale)], scale: 1)
        outlines.withLock { (table: inout [OutlineKey: Path]) -> Void in table[key] = made }
        return made
    }

    /// `points`: the size the frame is shown at, as the line has a width of its own.
    static func line(_ line: HandFrameLine, variant: Int, points: CGFloat) -> Path {
        let key: LineKey = LineKey(line: line, variant: variant, points: Int(points.rounded()))
        let found: Path? = lines.withLock { (table: inout [LineKey: Path]) -> Path? in table[key] }
        if let found: Path = found { return found }
        let made: Path = Path(handOutline: HandFrames.line(line, variant: variant, points: Double(key.points)), scale: 1)
        lines.withLock { (table: inout [LineKey: Path]) -> Void in table[key] = made }
        return made
    }
}

/// The square of a cover as a hand cuts it. The same key always has the same square. `points` is the size it is shown at.
struct HandSquare: Shape {
    let variant: Int
    let points: CGFloat

    init(key: String?, points: CGFloat) {
        variant = HandFrames.variant(for: key)
        self.points = points
    }

    func path(in rect: CGRect) -> Path {
        HandFramePaths.outline(.square, variant: variant, scale: HandFrameScale(points: Double(points)))
            .applying(HandFit(box: HandFramePaths.box, in: rect).transform)
    }
}

/// The circle of an artist, and the round buttons of the player.
struct HandCircle: Shape {
    let variant: Int
    let points: CGFloat

    init(variant: Int, points: CGFloat) {
        self.variant = variant
        self.points = points
    }

    init(key: String?, points: CGFloat) {
        self.init(variant: HandFrames.variant(for: key), points: points)
    }

    func path(in rect: CGRect) -> Path {
        HandFramePaths.outline(.circle, variant: variant, scale: HandFrameScale(points: Double(points)))
            .applying(HandFit(box: HandFramePaths.box, in: rect).transform)
    }
}

/// The line that goes with a frame. Fill it, never stroke it.
struct HandFrameLineShape: Shape {
    let line: HandFrameLine
    let variant: Int
    let points: CGFloat

    func path(in rect: CGRect) -> Path {
        HandFramePaths.line(line, variant: variant, points: points)
            .applying(HandFit(box: HandFramePaths.box, in: rect).transform)
    }
}

/// The line of an artist's circle: on the edge in a row, a groove around it on a page.
struct ArtistFrameLine: View {
    let name: String
    let points: CGFloat
    @Environment(\.theme) private var theme

    var body: some View {
        let isLarge: Bool = Double(points) >= HandFrames.grooveFrom
        HandFrameLineShape(line: isLarge ? .groove : .edge, variant: HandFrames.variant(for: name), points: points)
            .fill(theme.textSecondary.opacity(isLarge ? 0.6 : 0.5))
    }
}

/// How a picture is cut. The frame is drawn into the thumbnail once, off the main actor: on screen it is a plain image,
/// so a list scrolls without a mask per row (docs/DESIGN.md "Frames").
struct HandCut: Sendable, Hashable {
    let form: HandFrameForm
    let variant: Int
    /// The size it is shown at.
    let points: Int

    /// A cover: cropped around its middle, with the rim that keeps a dark one apart from the ink.
    static func cover(key: String, points: CGFloat) -> HandCut {
        return HandCut(form: .square, variant: HandFrames.variant(for: key), points: Int(points.rounded()))
    }

    /// An artist: cropped from the top, where the faces are.
    static func artist(name: String, points: CGFloat) -> HandCut {
        return HandCut(form: .circle, variant: HandFrames.variant(for: name), points: Int(points.rounded()))
    }

    /// The name of the picture `file` with this cut, in `CoverCache`.
    func cacheName(_ file: String) -> String {
        return "\(form == .square ? "square" : "circle")\(variant)|\(points)|\(file)"
    }

    /// A square image of `pixels` a side, clear outside the frame. Call it off the main actor.
    func image(_ picture: CGImage, pixels: Int) -> CGImage? {
        guard pixels > 0, picture.width > 0, picture.height > 0,
            let context: CGContext = HandCut.context(pixels: pixels, like: picture) else { return nil }
        let side: CGFloat = CGFloat(pixels)
        // The outline is drawn with y down, a bitmap context has y up.
        let place: CGAffineTransform = CGAffineTransform(a: side, b: 0, c: 0, d: -side, tx: 0, ty: side)
        let scale: HandFrameScale = HandFrameScale(points: Double(points))
        context.addPath(HandFramePaths.outline(form, variant: variant, scale: scale).applying(place).cgPath)
        context.clip()
        let width: CGFloat = CGFloat(picture.width)
        let height: CGFloat = CGFloat(picture.height)
        let zoom: CGFloat = max(side / width, side / height)
        let drawn: CGSize = CGSize(width: width * zoom, height: height * zoom)
        let bottom: CGFloat = form == .square ? (side - drawn.height) / 2 : side - drawn.height
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(x: (side - drawn.width) / 2, y: bottom, width: drawn.width, height: drawn.height))
        if form == .square {
            context.setBlendMode(.lighten)
            context.setFillColor(CGColor.token(HandFrames.rimColor))
            context.addPath(
                HandFramePaths.line(.rim, variant: variant, points: CGFloat(points)).applying(place).cgPath)
            context.fillPath()
        }
        return context.makeImage()
    }

    private static func context(pixels: Int, like picture: CGImage) -> CGContext? {
        let layout: UInt32 = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        // A wide-gamut cover stays wide; a grey or CMYK one becomes sRGB.
        if let own: CGColorSpace = picture.colorSpace, own.model == .rgb, own.supportsOutput,
            let context: CGContext = CGContext(
                data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: own,
                bitmapInfo: layout) {
            return context
        }
        return CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: layout)
    }
}
