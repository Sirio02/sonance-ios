import Foundation
import SonanceAudio
import XCTest
@testable import Sonance

/// Slice 5.3b (ADR 0040): the equalizer's state, its storage and what it hands to the engine.
@MainActor
final class EqualizerModelTests: XCTestCase {
    private var suiteName: String = ""
    private var defaults: UserDefaults = .standard

    override func setUp() {
        super.setUp()
        suiteName = "EqualizerModelTests." + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName) ?? .standard
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makeModel() -> EqualizerModel {
        EqualizerModel(defaults: defaults)
    }

    private final class Calls {
        var all: [(gains: [Float], preamp: Float)] = []
    }

    private func recording(_ model: EqualizerModel) -> Calls {
        let calls: Calls = Calls()
        model.apply = { (gains: [Float], preamp: Float) in calls.all.append((gains, preamp)) }
        return calls
    }

    private let zeros: [Float] = Array(repeating: 0, count: 10)

    func testDefaultsAreOffAndFlat() {
        let model: EqualizerModel = makeModel()
        XCTAssertFalse(model.isEnabled)
        XCTAssertEqual(model.choice, .preset(.flat))
        XCTAssertEqual(model.gains, zeros)
        XCTAssertTrue(model.isAutomaticPreamp)
        XCTAssertEqual(model.summary, "spento")
    }

    func testChoicesSurviveARelaunch() {
        let model: EqualizerModel = makeModel()
        model.setEnabled(true)
        model.select(.preset(.bassBoost))
        let again: EqualizerModel = makeModel()
        XCTAssertTrue(again.isEnabled)
        XCTAssertEqual(again.choice, .preset(.bassBoost))
        XCTAssertEqual(defaults.string(forKey: EqualizerModel.presetKey), "bassBoost")
    }

    func testMovingASliderOnAPresetStartsFromThePresetAndBecomesCustom() {
        let model: EqualizerModel = makeModel()
        model.setEnabled(true)
        model.select(.preset(.bassBoost))
        let before: [Float] = model.gains
        model.setGain(band: 5, to: 3)
        XCTAssertEqual(model.choice, .custom)
        var expected: [Float] = before
        expected[5] = 3
        XCTAssertEqual(model.gains, expected)
        model.commitEdit()
        XCTAssertEqual(defaults.string(forKey: EqualizerModel.presetKey), "custom")
        let again: EqualizerModel = makeModel()
        XCTAssertEqual(again.choice, .custom)
        XCTAssertEqual(again.gains, expected)
    }

    func testCustomGainsAreKeptWhileAPresetIsTried() {
        let model: EqualizerModel = makeModel()
        model.setEnabled(true)
        model.select(.custom)
        model.setGain(band: 0, to: 4)
        model.setGain(band: 9, to: -2.5)
        model.commitEdit()
        let mine: [Float] = model.gains
        model.select(.preset(.voice))
        XCTAssertNotEqual(model.gains, mine)
        model.select(.custom)
        XCTAssertEqual(model.gains, mine)
        XCTAssertEqual(makeModel().customGains, mine)
    }

    func testStepsAndRange() {
        let model: EqualizerModel = makeModel()
        model.select(.custom)
        model.setGain(band: 1, to: 3.3)
        XCTAssertEqual(model.gains[1], 3.5)
        model.setGain(band: 2, to: 40)
        XCTAssertEqual(model.gains[2], 12)
        model.setGain(band: 3, to: -40)
        XCTAssertEqual(model.gains[3], -12)
        model.setGain(band: 4, to: .nan)
        XCTAssertEqual(model.gains[4], 0)
    }

    func testOffAndFlatSendZeros() {
        let model: EqualizerModel = makeModel()
        let calls: Calls = recording(model)
        model.select(.preset(.bassBoost))
        XCTAssertEqual(calls.all.last?.gains, zeros, "off: zeros")
        XCTAssertEqual(calls.all.last?.preamp, 0)
        model.setEnabled(true)
        XCTAssertNotEqual(calls.all.last?.gains, zeros)
        model.select(.preset(.flat))
        XCTAssertEqual(calls.all.last?.gains, zeros, "flat: zeros")
        XCTAssertEqual(calls.all.last?.preamp, 0)
        model.setEnabled(false)
        XCTAssertEqual(calls.all.last?.gains, zeros)
    }

    func testAutomaticPreampFollowsTheGains() {
        let model: EqualizerModel = makeModel()
        model.setEnabled(true)
        model.select(.preset(.bassBoost))
        let expected: Float = EqualizerModel.clampedPreamp(EQPreset.automaticPreamp(for: model.gains))
        XCTAssertTrue(model.isAutomaticPreamp)
        XCTAssertEqual(model.preamp, expected)
        XCTAssertLessThanOrEqual(model.preamp, 0)
    }

    func testManualPreampStartsFromTheAutomaticOneAndIsStored() {
        let model: EqualizerModel = makeModel()
        let calls: Calls = recording(model)
        model.setEnabled(true)
        model.select(.preset(.bassBoost))
        let automatic: Float = model.preamp
        model.setManualPreamp(true)
        XCTAssertFalse(model.isAutomaticPreamp)
        XCTAssertEqual(model.preamp, automatic)
        model.setPreampLevel(-20)
        XCTAssertEqual(model.preamp, -12)
        model.setPreampLevel(-4.2)
        XCTAssertEqual(model.preamp, -4)
        XCTAssertEqual(calls.all.last?.preamp, -4)
        model.commitEdit()
        XCTAssertEqual(makeModel().manualPreamp, -4)
        model.setManualPreamp(false)
        XCTAssertTrue(makeModel().isAutomaticPreamp)
    }

    func testCorruptStoredValuesFallBackToSafeOnes() {
        defaults.set([1.0, 2.0, 3.0], forKey: EqualizerModel.customKey)
        defaults.set("nonsense", forKey: EqualizerModel.presetKey)
        defaults.set([Double.nan], forKey: EqualizerModel.preampKey)
        var model: EqualizerModel = makeModel()
        XCTAssertEqual(model.customGains, zeros, "wrong count")
        XCTAssertEqual(model.choice, .preset(.flat), "unknown preset")
        XCTAssertTrue(model.isAutomaticPreamp, "non-finite preamp")

        var wild: [Double] = Array(repeating: 0, count: 10)
        wild[0] = 99
        wild[1] = -99
        wild[2] = 1.26
        defaults.set(wild, forKey: EqualizerModel.customKey)
        defaults.set([5.0], forKey: EqualizerModel.preampKey)
        model = makeModel()
        XCTAssertEqual(model.customGains[0], 12)
        XCTAssertEqual(model.customGains[1], -12)
        XCTAssertEqual(model.customGains[2], 1.5)
        XCTAssertEqual(model.manualPreamp, 0, "a boost above 0 dB is clamped")

        wild[3] = .infinity
        defaults.set(wild, forKey: EqualizerModel.customKey)
        defaults.set([1.0, 2.0], forKey: EqualizerModel.preampKey)
        model = makeModel()
        XCTAssertEqual(model.customGains, zeros, "non-finite value")
        XCTAssertNil(model.manualPreamp, "two values")
    }

    func testNothingIsWrittenDuringADragOnlyAtItsEnd() {
        let model: EqualizerModel = makeModel()
        model.setEnabled(true)
        model.select(.preset(.voice))
        XCTAssertEqual(defaults.string(forKey: EqualizerModel.presetKey), "voice")
        let storedCustom: [Double]? = defaults.array(forKey: EqualizerModel.customKey) as? [Double]
        model.setGain(band: 4, to: 2)
        model.setGain(band: 4, to: 3)
        model.setGain(band: 4, to: 4)
        XCTAssertEqual(defaults.string(forKey: EqualizerModel.presetKey), "voice", "still the old value")
        XCTAssertEqual(defaults.array(forKey: EqualizerModel.customKey) as? [Double], storedCustom)
        model.setManualPreamp(true)
        let storedPreamp: [Double]? = defaults.array(forKey: EqualizerModel.preampKey) as? [Double]
        XCTAssertEqual(storedPreamp?.count, 1, "the mode switch is a discrete action")
        model.setPreampLevel(-3)
        model.setPreampLevel(-6)
        XCTAssertEqual(defaults.array(forKey: EqualizerModel.preampKey) as? [Double], storedPreamp)
        model.commitEdit()
        XCTAssertEqual(defaults.string(forKey: EqualizerModel.presetKey), "custom")
        XCTAssertEqual((defaults.array(forKey: EqualizerModel.customKey) as? [Double])?[4], 4)
        XCTAssertEqual(defaults.array(forKey: EqualizerModel.preampKey) as? [Double], [-6])
    }

    func testApplyIsCalledAtEveryChangeIncludingDuringADrag() {
        let model: EqualizerModel = makeModel()
        let calls: Calls = recording(model)
        model.setEnabled(true)
        model.select(.custom)
        let base: Int = calls.all.count
        model.setGain(band: 2, to: 1)
        model.setGain(band: 2, to: 2)
        model.setGain(band: 2, to: 2)
        XCTAssertEqual(calls.all.count, base + 2, "an unchanged value is not sent again")
        XCTAssertEqual(calls.all.last?.gains[2], 2)
        model.applyNow()
        XCTAssertEqual(calls.all.count, base + 3)
    }

    func testReloadReadsTheStoredValuesAndApplies() {
        let model: EqualizerModel = makeModel()
        let calls: Calls = recording(model)
        model.setEnabled(true)
        model.select(.preset(.bright))
        defaults.set(false, forKey: EqualizerModel.enabledKey)
        defaults.set("warmVinyl", forKey: EqualizerModel.presetKey)
        calls.all.removeAll()
        model.reload()
        XCTAssertFalse(model.isEnabled)
        XCTAssertEqual(model.choice, .preset(.warmVinyl))
        XCTAssertEqual(calls.all.count, 1)
        XCTAssertEqual(calls.all.last?.gains, zeros, "off after the reload")
    }

    func testResetGoesFlatAndClearsTheCustomCurveButKeepsTheSwitch() {
        let model: EqualizerModel = makeModel()
        model.setEnabled(true)
        model.select(.custom)
        model.setGain(band: 0, to: 6)
        model.setManualPreamp(true)
        model.reset()
        XCTAssertTrue(model.isEnabled)
        XCTAssertEqual(model.choice, .preset(.flat))
        XCTAssertEqual(model.customGains, zeros)
        XCTAssertTrue(model.isAutomaticPreamp)
    }

    func testSummaryIsOneItalianLine() {
        let model: EqualizerModel = makeModel()
        model.setEnabled(true)
        XCTAssertEqual(model.summary, "Piatto, nessuna correzione")
        model.select(.preset(.bassBoost))
        XCTAssertTrue(model.summary.hasPrefix("Bassi, preamp "), model.summary)
        XCTAssertTrue(model.summary.hasSuffix(" dB"), model.summary)
        model.setManualPreamp(true)
        XCTAssertTrue(model.summary.hasSuffix("(manuale)"), model.summary)
        XCTAssertEqual(EqualizerModel.decibels(-6), "-6,0")
        XCTAssertEqual(EqualizerModel.decibels(0), "0,0")
    }
}
