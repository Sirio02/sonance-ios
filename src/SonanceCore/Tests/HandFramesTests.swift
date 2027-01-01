import SonanceCore
import XCTest

final class HandFramesTests: XCTestCase {
    private func area(_ form: HandFrameForm) -> Double {
        return form == .square ? 1 : Double.pi / 4
    }

    func testEveryOutlineTouchesTheBoxAndStaysInside() {
        for form in HandFrameForm.allCases {
            for scale in HandFrameScale.allCases {
                for variant in 0..<HandFrames.variants {
                    let name: String = "\(form) \(scale) \(variant)"
                    let points: [HandPoint] = HandFrames.outline(form, variant: variant, scale: scale)
                    XCTAssertGreaterThan(points.count, 60, name)
                    let xs: [Double] = points.map { (p: HandPoint) -> Double in p.x }
                    let ys: [Double] = points.map { (p: HandPoint) -> Double in p.y }
                    XCTAssertEqual(xs.min() ?? -1, 0, accuracy: 1e-9, name)
                    XCTAssertEqual(ys.min() ?? -1, 0, accuracy: 1e-9, name)
                    XCTAssertEqual(xs.max() ?? -1, 1, accuracy: 1e-9, name)
                    XCTAssertEqual(ys.max() ?? -1, 1, accuracy: 1e-9, name)
                }
            }
        }
    }

    func testAnOutlineIsClosedWithoutKinks() {
        for form in HandFrameForm.allCases {
            for scale in HandFrameScale.allCases {
                for variant in 0..<HandFrames.variants {
                    let points: [HandPoint] = HandFrames.outline(form, variant: variant, scale: scale)
                    let count: Int = points.count
                    for index in 0..<count {
                        let a: HandPoint = points[index]
                        let b: HandPoint = points[(index + 1) % count]
                        let c: HandPoint = points[(index + 2) % count]
                        let ux: Double = b.x - a.x
                        let uy: Double = b.y - a.y
                        let vx: Double = c.x - b.x
                        let vy: Double = c.y - b.y
                        let lengths: Double = ((ux * ux + uy * uy) * (vx * vx + vy * vy)).squareRoot()
                        XCTAssertGreaterThan(lengths, 0, "\(form) \(scale) \(variant) \(index)")
                        // Less than 26 degrees from one piece to the next, across the join too.
                        XCTAssertGreaterThan((ux * vx + uy * vy) / lengths, 0.9, "\(form) \(scale) \(variant) \(index)")
                    }
                }
            }
        }
    }

    func testAPictureIsNotVisiblyCropped() {
        for form in HandFrameForm.allCases {
            for scale in HandFrameScale.allCases {
                for variant in 0..<HandFrames.variants {
                    let drawn: Double = HandLine.signedArea(HandFrames.outline(form, variant: variant, scale: scale))
                    let ratio: Double = drawn / area(form)
                    XCTAssertGreaterThan(ratio, 0.97, "\(form) \(scale) \(variant)")
                    XCTAssertLessThan(ratio, 1.01, "\(form) \(scale) \(variant)")
                }
            }
        }
    }

    func testTheLineOfACircleStaysNearItAndNeverCloses() {
        for place in [HandFrameLine.edge, HandFrameLine.groove] {
            for points in [44.0, 88.0, 160.0, 300.0] {
                for variant in 0..<HandFrames.variants {
                    let name: String = "\(place) \(points) \(variant)"
                    let polygons: [[HandPoint]] = HandFrames.line(place, variant: variant, points: points)
                    XCTAssertEqual(polygons.count, 3, "\(name): the line and its two ends")
                    // Points outside the frame.
                    let weight: Double = max(1, points / 160)
                    let allowed: Double = (place == .groove ? 3.3 * weight : 0.2) / points
                    for polygon in polygons {
                        XCTAssertGreaterThan(HandLine.signedArea(polygon), 0, name)
                        for point in polygon {
                            XCTAssertTrue(point.x >= -allowed && point.x <= 1 + allowed, "\(name): \(point.x)")
                            XCTAssertTrue(point.y >= -allowed && point.y <= 1 + allowed, "\(name): \(point.y)")
                        }
                    }
                    guard let first: HandPoint = polygons.first?.first, let last: HandPoint = polygons.last?.first
                    else { continue }
                    let dx: Double = first.x - last.x
                    let dy: Double = first.y - last.y
                    XCTAssertGreaterThan((dx * dx + dy * dy).squareRoot(), 0.05, "\(name): the opening")
                }
            }
        }
        XCTAssertTrue(HandFrames.line(.rim, variant: 0, points: 0).isEmpty)
    }

    func testTheRimOfACoverHasNoOpening() {
        for points in [44.0, 120.0, 180.0, 300.0] {
            for variant in 0..<HandFrames.variants {
                let name: String = "\(points) \(variant)"
                let bands: [[HandPoint]] = HandFrames.line(.rim, variant: variant, points: points)
                XCTAssertEqual(bands.count, 2, name)
                guard bands.count == 2 else { continue }
                let outer: [HandPoint] = bands[0]
                let inner: [HandPoint] = Array(bands[1].reversed())
                XCTAssertEqual(outer, HandFrames.outline(.square, variant: variant, scale: HandFrameScale(points: points)))
                XCTAssertGreaterThan(HandLine.signedArea(outer), 0, name)
                XCTAssertLessThan(HandLine.signedArea(bands[1]), 0, "\(name): a hole, wound the other way")
                XCTAssertEqual(outer.count, inner.count, name)
                var widths: [Double] = []
                for (a, b) in zip(outer, inner) {
                    widths.append(HandLine.length([a, b]) * points)
                }
                for index in widths.indices {
                    XCTAssertGreaterThanOrEqual(widths[index], 0.6 - 1e-9, "\(name) \(index)")
                    XCTAssertLessThanOrEqual(widths[index], 1.2 + 1e-9, "\(name) \(index)")
                    // No step anywhere, the join of the last point with the first included.
                    let next: Double = widths[(index + 1) % widths.count]
                    XCTAssertEqual(widths[index], next, accuracy: 0.06, "\(name) \(index)")
                }
            }
        }
    }

    func testAnItemKeepsItsDrawing() {
        XCTAssertEqual(HandFrames.variant(for: nil), 0)
        // Fixed numbers: `Hasher` would give others at every launch.
        XCTAssertEqual(HandFrames.variant(for: "Orsa Minore"), 2)
        XCTAssertEqual(HandFrames.variant(for: "Marea Alta"), 0)
        var counts: [Int] = [Int](repeating: 0, count: HandFrames.variants)
        for index in 0..<300 {
            counts[HandFrames.variant(for: "cover-\(index).jpg")] += 1
        }
        for count in counts { XCTAssertGreaterThan(count, 60) }
        for form in HandFrameForm.allCases {
            XCTAssertNotEqual(
                HandFrames.outline(form, variant: 0, scale: .small), HandFrames.outline(form, variant: 1, scale: .small))
        }
        // Out of range is the nearest one, never a crash.
        XCTAssertEqual(
            HandFrames.outline(.square, variant: 9, scale: .small), HandFrames.outline(.square, variant: 2, scale: .small))
    }

    func testTheHandWandersLessOnALargePicture() {
        XCTAssertEqual(HandFrameScale(points: 44), .small)
        XCTAssertEqual(HandFrameScale(points: 180), .medium)
        XCTAssertEqual(HandFrameScale(points: 300), .large)
        for variant in 0..<HandFrames.variants {
            let areas: [Double] = HandFrameScale.allCases.map { (scale: HandFrameScale) -> Double in
                HandLine.signedArea(HandFrames.outline(.square, variant: variant, scale: scale))
            }
            XCTAssertEqual(areas, areas.sorted())
        }
    }
}
