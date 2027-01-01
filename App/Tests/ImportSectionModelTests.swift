import Foundation
import XCTest
@testable import Sonance

/// Summary and failure cards of the Home import section, driven by the demo snapshots (`import.demo`): closing a
/// card hides that card only.
@MainActor
final class ImportSectionModelTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // A crashed earlier run may have left the key in the host app's defaults.
        UserDefaults.standard.removeObject(forKey: ImportSectionModel.demoKey)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: ImportSectionModel.demoKey)
        super.tearDown()
    }

    private func makeModel(_ demo: ImportSectionModel.Demo) -> ImportSectionModel {
        UserDefaults.standard.set(demo.rawValue, forKey: ImportSectionModel.demoKey)
        return ImportSectionModel()
    }

    func testSummaryShowsUntilDismissed() {
        let model: ImportSectionModel = makeModel(.summary)
        XCTAssertNotNil(model.summary)
        XCTAssertNil(model.failure)
        model.dismissSummary()
        XCTAssertNil(model.summary)
    }

    func testFailureShowsUntilDismissed() {
        let model: ImportSectionModel = makeModel(.failed)
        XCTAssertNotNil(model.failure)
        XCTAssertNil(model.summary)
        model.dismissFailure()
        XCTAssertNil(model.failure)
    }

    func testProgressAndInboxStatesShowNeitherCard() {
        XCTAssertNil(makeModel(.progress).summary)
        XCTAssertNil(makeModel(.progress).failure)
        let inbox: ImportSectionModel = makeModel(.inbox)
        XCTAssertNil(inbox.summary)
        XCTAssertNil(inbox.failure)
        XCTAssertGreaterThan(inbox.failedInboxCount, 0)
    }
}
