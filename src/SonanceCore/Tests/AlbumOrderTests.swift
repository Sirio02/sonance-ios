import SonanceCore
import XCTest

final class AlbumOrderTests: XCTestCase {
    func testDiscThenNumber() {
        let discs: [Int?] = [2, 1, 1, 2]
        let numbers: [Int?] = [1, 2, 1, 2]
        XCTAssertEqual(AlbumOrder.order(discs: discs, numbers: numbers), [2, 1, 0, 3])
        XCTAssertTrue(AlbumOrder.hasSeveralDiscs(discs))
    }

    func testUnknownNumbersLastAndStable() {
        let order: [Int] = AlbumOrder.order(discs: [nil, nil, nil], numbers: [nil, 3, nil])
        XCTAssertEqual(order, [1, 0, 2])
    }

    func testUnknownDiscCountsAsOne() {
        XCTAssertFalse(AlbumOrder.hasSeveralDiscs([nil, 1, 1]))
        XCTAssertTrue(AlbumOrder.hasSeveralDiscs([nil, 2]))
        XCTAssertFalse(AlbumOrder.hasSeveralDiscs([]))
    }

    func testEmpty() {
        XCTAssertEqual(AlbumOrder.order(discs: [], numbers: []), [])
    }
}
