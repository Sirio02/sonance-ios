import SonanceCore
import XCTest

// Mood measurement (slice 7.5): the six groups on invented libraries.
final class MoodGroupingTests: XCTestCase {
    private func track(_ level: Double, _ brightness: Double, _ tempo: Double?) -> MoodFeatures {
        return MoodFeatures(
            energyDB: level, energyRangeDB: 6, brightnessHz: brightness, tempo: tempo, beatStrength: 0.5)
    }

    private func group(of id: Int64, in results: [MoodGroupResult]) -> MoodGroup? {
        return results.first { (result: MoodGroupResult) -> Bool in result.trackIDs.contains(id) }?.group
    }

    func testAlwaysTheSixGroupsInOrder() {
        let empty: [MoodGroupResult] = MoodGrouping.groups([:])
        XCTAssertEqual(empty.map { (result: MoodGroupResult) -> MoodGroup in result.group }, MoodGroup.allCases)
        XCTAssertTrue(empty.allSatisfy { (result: MoodGroupResult) -> Bool in
            result.trackIDs.isEmpty && result.energyDB == nil && result.brightnessHz == nil && result.tempo == nil
        })
    }

    /// 20 tracks of each kind: almost all of them land together, every track in one group.
    func testKindsThatAListenerWouldTellApart() {
        let kinds: [(group: MoodGroup, level: Double, brightness: Double, tempo: Double)] = [
            (.calm, -24, 3_000, 75), (.night, -24, 1_100, 75), (.slow, -16, 2_000, 70),
            (.moving, -16.5, 2_300, 125), (.energy, -9, 3_600, 150), (.power, -9, 1_300, 140),
        ]
        var library: [Int64: MoodFeatures] = [:]
        for step in 0..<20 {
            for (index, kind) in kinds.enumerated() {
                let shift = Double(step)
                library[Int64(step * kinds.count + index)] = track(
                    kind.level + 0.05 * shift, kind.brightness + 10 * shift, kind.tempo + 0.2 * shift)
            }
        }
        let results: [MoodGroupResult] = MoodGrouping.groups(library)
        for (index, kind) in kinds.enumerated() {
            let ids: [Int64] = (0..<20).map { (step: Int) -> Int64 in Int64(step * kinds.count + index) }
            let right: Int = ids.filter { (id: Int64) -> Bool in group(of: id, in: results) == kind.group }.count
            XCTAssertGreaterThanOrEqual(right, 15, "\(kind.group)")
        }
        let all: [Int64] = results.flatMap { (result: MoodGroupResult) -> [Int64] in result.trackIDs }
        XCTAssertEqual(all.sorted(), library.keys.sorted())
    }

    /// With one track the invented reference decides.
    func testALibraryOfOneTrack() {
        let expected: [(MoodFeatures, MoodGroup)] = [
            (track(-26, 950, nil), .night), (track(-26, 3_500, 65), .calm), (track(-9, 3_700, 160), .energy),
            (track(-9, 1_000, 150), .power), (track(-16, 2_000, nil), .slow), (track(-10, 3_000, nil), .energy),
        ]
        for (features, kind) in expected {
            XCTAssertEqual(group(of: 7, in: MoodGrouping.groups([7: features])), kind)
        }
    }

    func testEqualTracksStayTogetherAndTheAnswerIsAlwaysTheSame() {
        var library: [Int64: MoodFeatures] = [:]
        for id: Int64 in 1...50 { library[id] = track(-14, 2_000, 120) }
        let results: [MoodGroupResult] = MoodGrouping.groups(library)
        XCTAssertEqual(results.filter { (result: MoodGroupResult) -> Bool in !result.trackIDs.isEmpty }.count, 1)
        XCTAssertEqual(results, MoodGrouping.groups(library))
        let all: [Int64] = results.flatMap { (result: MoodGroupResult) -> [Int64] in result.trackIDs }
        XCTAssertEqual(all, Array(Int64(1)...50))
    }

    func testTheMostTypicalTrackComesFirst() throws {
        // Three quiet and dark tracks: the quietest and darkest leads.
        let results: [MoodGroupResult] = MoodGrouping.groups([
            1: track(-22, 1_650, 75), 2: track(-30, 700, 60), 3: track(-24, 1_300, 72),
        ])
        let night: MoodGroupResult = try XCTUnwrap(results.first { (result: MoodGroupResult) -> Bool in
            result.group == .night
        })
        XCTAssertEqual(night.trackIDs.first, 2)
    }

    func testMeansLeaveOutTheMissingTempoAndDamagedNumbers() throws {
        let results: [MoodGroupResult] = MoodGrouping.groups([
            1: track(-26, 1_000, nil), 2: track(-28, 800, 60), 3: track(Double.nan, 1_000, 100),
            4: track(-20, 1_000, Double.infinity),
        ])
        let night: MoodGroupResult = try XCTUnwrap(results.first { (result: MoodGroupResult) -> Bool in
            result.group == .night
        })
        XCTAssertEqual(night.trackIDs.sorted(), [1, 2])
        XCTAssertEqual(try XCTUnwrap(night.energyDB), -27, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(night.brightnessHz), 900, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(night.tempo), 60, accuracy: 1e-9)
        XCTAssertNil(group(of: 3, in: results))
        XCTAssertNil(group(of: 4, in: results))
    }
}
