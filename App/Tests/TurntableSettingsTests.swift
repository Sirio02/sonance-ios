import XCTest
@testable import Sonance

/// Slice 7.4 (ADR 0050): what is read back from the defaults, and the gain handed to the engine.
@MainActor
final class TurntableSettingsTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite: String = "sonance.tests.turntable"

    override func setUp() async throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testNeverSetIsTheEnginesOwnTimesAndZeroIsZero() {
        XCTAssertEqual(TurntableSettings.start(defaults), 0.6)
        XCTAssertEqual(TurntableSettings.brake(defaults), 0.8)
        XCTAssertFalse(TurntableSettings.slip(defaults))
        defaults.set(0.0, forKey: TurntableSettings.startKey)
        defaults.set(9.0, forKey: TurntableSettings.brakeKey)
        XCTAssertEqual(TurntableSettings.start(defaults), 0)
        XCTAssertEqual(TurntableSettings.brake(defaults), 3)
    }

    func testTheSpeedStaysInRange() {
        XCTAssertEqual(PlaybackSpeed.usable(8), 2)
        XCTAssertEqual(PlaybackSpeed.usable(0), 0.5)
        XCTAssertEqual(PlaybackSpeed.usable(.nan), 1)
        XCTAssertTrue(PlaybackSpeed.choices.contains(1))
    }

    func testNoGainLeavesTheSamplesAlone() {
        XCTAssertEqual(LoudnessCoordinator.linear(0), 1)
        XCTAssertEqual(LoudnessCoordinator.linear(-20), 0.1, accuracy: 1e-6)
        XCTAssertFalse(LoudnessCoordinator.isOn(defaults), "off until the user asks for it")
    }
}
