import CoreGraphics
import SonanceCore
import SwiftUI

// The hand line of SonanceCore (ADR 0061 #4) as paths to fill: every polygon is one closed subpath, all wound the same
// way, so the default non-zero fill joins them without seams.

extension CGPath {
    /// The polygons as one path: `scale` first, then `offset`.
    static func handOutline(_ polygons: [[HandPoint]], scale: CGFloat, offset: CGPoint = .zero) -> CGPath {
        let path: CGMutablePath = CGMutablePath()
        for polygon: [HandPoint] in polygons where polygon.count > 2 {
            for (index, point) in polygon.enumerated() {
                let place: CGPoint = CGPoint(
                    x: CGFloat(point.x) * scale + offset.x, y: CGFloat(point.y) * scale + offset.y)
                if index == 0 {
                    path.move(to: place)
                } else {
                    path.addLine(to: place)
                }
            }
            path.closeSubpath()
        }
        return path
    }
}

extension Path {
    init(handOutline polygons: [[HandPoint]], scale: CGFloat, offset: CGPoint = .zero) {
        self.init(CGPath.handOutline(polygons, scale: scale, offset: offset))
    }
}

/// How a drawing in its own box sits in a rectangle: aspect fit, centred. `box` starts at zero.
struct HandFit {
    let scale: CGFloat
    let offset: CGPoint

    init(box: CGSize, in rect: CGRect) {
        guard box.width > 0, box.height > 0, rect.width > 0, rect.height > 0 else {
            scale = 0
            offset = .zero
            return
        }
        let fitted: CGFloat = min(rect.width / box.width, rect.height / box.height)
        scale = fitted
        offset = CGPoint(x: rect.midX - box.width * fitted / 2, y: rect.midY - box.height * fitted / 2)
    }

    var transform: CGAffineTransform {
        CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: offset.x, ty: offset.y)
    }
}

/// A part of one stroke of the pen, from the fraction `from` to the fraction `to` of its length. `box` is the stroke's
/// own coordinate space, fitted in the shape's rectangle. `to` animates: the line draws itself.
struct HandStrokeShape: Shape {
    private let samples: [HandPoint]
    private let startWidth: Double
    private let endWidth: Double
    private let box: CGSize
    private let from: Double
    private var to: Double

    init(_ stroke: HandStroke, box: CGSize, from: Double = 0, to: Double = 1) {
        samples = HandLine.samples(stroke.spans)
        startWidth = stroke.startWidth
        endWidth = stroke.endWidth
        self.box = box
        self.from = from
        self.to = to
    }

    var animatableData: Double {
        get { to }
        set { to = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let fit: HandFit = HandFit(box: box, in: rect)
        guard fit.scale > 0 else { return Path() }
        let polygons: [[HandPoint]] = HandLine.outline(
            samples, startWidth: startWidth, endWidth: endWidth, from: from, to: to)
        return Path(handOutline: polygons, scale: fit.scale, offset: fit.offset)
    }
}
