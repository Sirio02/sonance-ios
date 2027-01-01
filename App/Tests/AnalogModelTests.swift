import XCTest
@testable import Sonance

/// "Analogico" (ADR 0067): its switch, and the equalizer that is never on with it.
@MainActor
final class AnalogModelTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        try XCTUnwrap(UserDefaults(suiteName: "sonance-analog-\(UUID().uuidString)"))
    }

    func testItIsOffAtFirstAndRemembered() throws {
        let defaults: UserDefaults = try makeDefaults()
        let model: AnalogModel = AnalogModel(defaults: defaults)
        XCTAssertFalse(model.isEnabled)
        var given: [Bool] = []
        model.apply = { (on: Bool) in given.append(on) }
        model.setEnabled(true)
        model.setEnabled(true)
        XCTAssertEqual(given, [true], "only a change is applied")
        XCTAssertTrue(AnalogModel(defaults: defaults).isEnabled)
    }

    func testOneTurnsTheOtherOffAndTheCurveStays() throws {
        let defaults: UserDefaults = try makeDefaults()
        let analog: AnalogModel = AnalogModel(defaults: defaults)
        let equalizer: EqualizerModel = EqualizerModel(defaults: defaults)
        AnalogModel.join(analog, equalizer)
        equalizer.select(.preset(.bassBoost))
        equalizer.setEnabled(true)
        analog.setEnabled(true)
        XCTAssertFalse(equalizer.isEnabled)
        XCTAssertEqual(equalizer.choice, .preset(.bassBoost))
        equalizer.setEnabled(true)
        XCTAssertFalse(analog.isEnabled)
        equalizer.setEnabled(false)
        XCTAssertFalse(analog.isEnabled, "turning one off turns nothing on")
    }

    /// A backup with the equalizer on, put over a phone with "Analogico" on.
    func testBothStoredOnTheEqualizerStays() throws {
        let defaults: UserDefaults = try makeDefaults()
        defaults.set(true, forKey: AnalogModel.key)
        defaults.set(true, forKey: EqualizerModel.enabledKey)
        let analog: AnalogModel = AnalogModel(defaults: defaults)
        let equalizer: EqualizerModel = EqualizerModel(defaults: defaults)
        AnalogModel.join(analog, equalizer)
        XCTAssertTrue(equalizer.isEnabled)
        XCTAssertFalse(analog.isEnabled)
        XCTAssertFalse(defaults.bool(forKey: AnalogModel.key))
    }
}
