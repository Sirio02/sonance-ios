import SonanceCore
import XCTest

final class PhotoCropTests: XCTestCase {
    func testUntouchedItIsTheMiddleSquare() throws {
        let wide: PhotoCrop = try XCTUnwrap(PhotoCrop(width: 1_200, height: 800))
        XCTAssertEqual(wide.square(x: 0, y: 0, zoom: 1), PhotoCrop.Square(x: 200, y: 0, side: 800))
        XCTAssertEqual(wide.fittedWidth, 1.5)
        XCTAssertEqual(wide.fittedHeight, 1)
        let tall: PhotoCrop = try XCTUnwrap(PhotoCrop(width: 800, height: 1_200))
        XCTAssertEqual(tall.square(x: 0, y: 0, zoom: 1), PhotoCrop.Square(x: 0, y: 200, side: 800))
    }

    func testThePictureFollowsTheFinger() throws {
        let crop: PhotoCrop = try XCTUnwrap(PhotoCrop(width: 1_000, height: 1_000))
        // Dragged to the right by a quarter of a frame: what is kept lies more to the left.
        XCTAssertEqual(crop.square(x: 0.25, y: 0, zoom: 2), PhotoCrop.Square(x: 125, y: 250, side: 500))
    }

    func testNoGapIsEverLeft() throws {
        let crop: PhotoCrop = try XCTUnwrap(PhotoCrop(width: 1_200, height: 800))
        XCTAssertEqual(crop.square(x: 9, y: 9, zoom: 1), PhotoCrop.Square(x: 0, y: 0, side: 800))
        XCTAssertEqual(crop.square(x: -9, y: -9, zoom: 1), PhotoCrop.Square(x: 400, y: 0, side: 800))
        for zoom: Double in [0, 1, 1.7, 5, 80, .nan, .infinity] {
            for move: Double in [-3, -0.4, 0, 0.7, 3, .nan] {
                let square: PhotoCrop.Square = crop.square(x: move, y: move, zoom: zoom)
                XCTAssertGreaterThanOrEqual(square.x, 0)
                XCTAssertGreaterThanOrEqual(square.y, 0)
                XCTAssertLessThanOrEqual(square.x + square.side, 1_200.000_1)
                XCTAssertLessThanOrEqual(square.y + square.side, 800.000_1)
                XCTAssertGreaterThanOrEqual(square.side, 160)
            }
        }
    }

    func testAPictureWithoutAreaIsRefused() {
        XCTAssertNil(PhotoCrop(width: 0, height: 10))
        XCTAssertNil(PhotoCrop(width: 10, height: .nan))
    }
}
