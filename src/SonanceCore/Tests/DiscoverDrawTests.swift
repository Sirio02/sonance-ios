import XCTest
@testable import SonanceCore

final class DiscoverDrawTests: XCTestCase {
    /// SplitMix64: the same draws at every run.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed: UInt64 = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    private func record(_ id: String, artist: String, label: String? = nil) throws -> DiscoverSummary {
        let license: CreativeCommonsLicense = try XCTUnwrap(
            CreativeCommonsLicense(url: "https://creativecommons.org/licenses/by/4.0/"))
        return DiscoverSummary(id: id, title: "Porto", artist: artist, label: label, license: license)
    }

    func testWithoutAGenreEveryYearComesOut() {
        var random: Seeded = Seeded(state: 1)
        let years: Set<Int?> = Set((0..<600).map { (_: Int) -> Int? in
            DiscoverDraw.scope(genre: nil, currentYear: 2026, using: &random).year
        })
        XCTAssertEqual(years, Set((2003...2026).map { (year: Int) -> Int? in year }))
        XCTAssertEqual(
            DiscoverDraw.scope(genre: .jazz, currentYear: 2026, using: &random), DiscoverScope(genre: .jazz))
        XCTAssertEqual(DiscoverDraw.scope(genre: nil, currentYear: 1970, using: &random).year, 2003, "a wrong clock")
    }

    func testEveryPageOfAGenreComesOut() {
        var random: Seeded = Seeded(state: 2)
        var pages: Set<Int> = []
        for _ in 0..<500 {
            let slice: DiscoverSlice? = DiscoverDraw.slice(of: DiscoverScope(genre: .world), count: 230, using: &random)
            XCTAssertEqual(slice?.newestFirst, false)
            pages.insert(slice?.page ?? 0)
        }
        XCTAssertEqual(pages, [1, 2, 3, 4, 5])
        XCTAssertNil(DiscoverDraw.slice(of: DiscoverScope(), count: 0, using: &random))
        XCTAssertEqual(DiscoverDraw.slice(of: DiscoverScope(), count: 1, using: &random)?.page, 1)
    }

    /// 14,000 records: the first 10,000 from one end, the other 4,000 from the other, never past the site's limit.
    func testABigGenreIsReachedFromBothEnds() {
        var random: Seeded = Seeded(state: 3)
        var deepest: [Bool: Int] = [:]
        for _ in 0..<5_000 {
            guard let slice: DiscoverSlice = DiscoverDraw.slice(
                of: DiscoverScope(genre: .ambient), count: 14_000, using: &random) else { return XCTFail("no page") }
            deepest[slice.newestFirst] = max(deepest[slice.newestFirst] ?? 0, slice.page)
        }
        XCTAssertEqual(deepest[false], 200)
        XCTAssertEqual(deepest[true], 80)
        for _ in 0..<2_000 {
            let slice: DiscoverSlice? = DiscoverDraw.slice(of: DiscoverScope(), count: 90_000, using: &random)
            XCTAssertLessThanOrEqual((slice?.page ?? 999) * DiscoverDraw.pageSize, DiscoverDraw.reachable)
        }
    }

    func testAShelfMixesArtistsAndLabels() throws {
        var random: Seeded = Seeded(state: 4)
        var records: [DiscoverSummary] = []
        for number: Int in 0..<20 {
            records.append(try record("grande\(number)", artist: "Banda \(number)", label: "grande"))
        }
        for number: Int in 0..<4 { records.append(try record("uno\(number)", artist: "Banda Uno")) }
        records.append(try record("altro", artist: "Altra", label: "piccola"))
        let shelf: [DiscoverSummary] = DiscoverDraw.pick(4, from: records, seen: [], using: &random)
        XCTAssertEqual(shelf.count, 4)
        XCTAssertEqual(shelf.filter { $0.label == "grande" }.count, 2)
        XCTAssertEqual(shelf.filter { $0.artist == "Banda Uno" }.count, 1)
        XCTAssertEqual(DiscoverDraw.pick(12, from: records, seen: [], using: &random).count, 12, "the others fill it")
    }

    func testRecordsAlreadySeenAndDoublesStayOut() throws {
        var random: Seeded = Seeded(state: 5)
        let records: [DiscoverSummary] = [
            try record("a", artist: "A"), try record("b", artist: "B"), try record("b", artist: "B"),
        ]
        XCTAssertEqual(DiscoverDraw.pick(5, from: records, seen: ["a"], using: &random).map(\.id), ["b"])
        XCTAssertTrue(DiscoverDraw.pick(5, from: records, seen: ["a", "b"], using: &random).isEmpty)
        XCTAssertTrue(DiscoverDraw.pick(0, from: records, seen: [], using: &random).isEmpty)
    }

    /// The order of the page (or the fame of a record) gives no advantage.
    func testEveryRecordOfAPageComesOutAsOften() throws {
        var random: Seeded = Seeded(state: 6)
        let records: [DiscoverSummary] = try (0..<10).map { (number: Int) throws -> DiscoverSummary in
            try record("\(number)", artist: "Banda \(number)")
        }
        var counts: [String: Int] = [:]
        for _ in 0..<5_000 {
            for drawn: DiscoverSummary in DiscoverDraw.pick(1, from: records, seen: [], using: &random) {
                counts[drawn.id, default: 0] += 1
            }
        }
        XCTAssertEqual(counts.count, 10)
        XCTAssertGreaterThan(counts.values.min() ?? 0, 400)
        XCTAssertLessThan(counts.values.max() ?? 0, 600)
    }
}
