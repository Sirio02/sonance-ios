import SonanceCore
import XCTest

final class AlbumOrderTests: XCTestCase {
    func testDiscThenNumber() {
        let discs: [Int?] = [2, 1, 1, 2]
        let numbers: [Int?] = [1, 2, 1, 2]
        XCTAssertEqual(AlbumOrder.order(discs: discs, numbers: numbers), [2, 1, 0, 3])
    }

    func testUnknownNumbersLastAndStable() {
        let order: [Int] = AlbumOrder.order(discs: [nil, nil, nil], numbers: [nil, 3, nil])
        XCTAssertEqual(order, [1, 0, 2])
    }

    func testUnknownDiscCountsAsOne() {
        XCTAssertEqual(AlbumOrder.order(discs: [2, nil, 1], numbers: [1, 2, 1]), [2, 1, 0])
    }

    func testEmpty() {
        XCTAssertEqual(AlbumOrder.order(discs: [], numbers: []), [])
    }
}
