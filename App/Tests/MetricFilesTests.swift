import Foundation
import XCTest
@testable import Sonance

/// The MetricKit payloads on disk: one file each, the newest five of a kind.
final class MetricFilesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonance-metric-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    private func names() throws -> [String] {
        return try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
    }

    func testThePayloadsOfOneDeliveryDoNotOverwriteEachOther() throws {
        let now: Date = Date(timeIntervalSince1970: 1_700_000_000.4)
        for byte: UInt8 in 1...3 { MetricFiles.save(Data([byte]), kind: "metric", in: folder, now: now) }
        XCTAssertEqual(try names(), [
            "metrickit-metric-1700000000-00.json", "metrickit-metric-1700000000-01.json",
            "metrickit-metric-1700000000-02.json",
        ])
        let last: Data = try Data(contentsOf: folder.appendingPathComponent("metrickit-metric-1700000000-02.json"))
        XCTAssertEqual(last, Data([3]))
    }

    func testOnlyTheNewestFiveOfAKindStay() throws {
        // Names of the versions before, without an index, and files of others.
        for second in 0..<7 {
            try Data([1]).write(to: folder.appendingPathComponent("metrickit-metric-170000000\(second).json"))
        }
        for other: String in ["metrickit-diagnostic-1600000000.json", "sonance.log"] {
            try Data([1]).write(to: folder.appendingPathComponent(other))
        }
        MetricFiles.save(Data([2]), kind: "metric", in: folder, now: Date(timeIntervalSince1970: 1_700_000_006))
        MetricFiles.prune(kind: "metric", in: folder)
        XCTAssertEqual(try names(), [
            "metrickit-diagnostic-1600000000.json", "metrickit-metric-1700000003.json", "metrickit-metric-1700000004.json",
            "metrickit-metric-1700000005.json", "metrickit-metric-1700000006-00.json", "metrickit-metric-1700000006.json",
            "sonance.log",
        ])
        MetricFiles.prune(kind: "diagnostic", in: folder)
        XCTAssertEqual(try names().count, 7)
    }
}
