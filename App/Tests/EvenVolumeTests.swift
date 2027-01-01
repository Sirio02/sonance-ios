import XCTest
@testable import Sonance

/// "Volume uniforme" (ADR 0067).
@MainActor
final class EvenVolumeTests: XCTestCase {
    func testDecibelsBecomeAGain() {
        XCTAssertEqual(LoudnessCoordinator.linear(0), 1, "the samples are left alone")
        XCTAssertEqual(LoudnessCoordinator.linear(-20), 0.1, accuracy: 1e-6)
        XCTAssertEqual(LoudnessCoordinator.linear(6), 1.995_26, accuracy: 1e-4)
    }

    /// Off until the user asks for it, also on a phone where a release up to #66 had it on.
    func testItIsOffWhateverAnOlderReleaseLeft() throws {
        let defaults: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: "sonance-even-\(UUID().uuidString)"))
        XCTAssertFalse(LoudnessCoordinator.isOn(defaults))
        defaults.set(true, forKey: "sound.evenVolume")
        XCTAssertFalse(LoudnessCoordinator.isOn(defaults))
        defaults.set(true, forKey: LoudnessCoordinator.key)
        XCTAssertTrue(LoudnessCoordinator.isOn(defaults))
    }

    func testTheVersionsOfTheForm() {
        XCTAssertEqual(
            TrackVersionChoice.allCases.map { (choice: TrackVersionChoice) -> String in choice.word },
            ["Live", "Remix", "Cover", "Acoustic", "Unplugged", "Demo"])
    }
}

/// The crossfade's sign in the player (ADR 0068).
@MainActor
final class CrossfadeSignTests: XCTestCase {
    func testATapGoesBackToTheLengthUsedLast() throws {
        let defaults: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: "sonance-fade-\(UUID().uuidString)"))
        XCTAssertEqual(SoundSection.toggledCrossfade(defaults), 4, "never used: four seconds")
        defaults.set(9.0, forKey: SoundSection.crossfadeKey)
        XCTAssertEqual(SoundSection.toggledCrossfade(defaults), 0)
        defaults.set(0.0, forKey: SoundSection.crossfadeKey)
        XCTAssertEqual(SoundSection.toggledCrossfade(defaults), 9)
        defaults.set(99.0, forKey: SoundSection.lastCrossfadeKey)
        XCTAssertEqual(SoundSection.toggledCrossfade(defaults), SoundSection.maximumCrossfade)
        defaults.set(Double.nan, forKey: SoundSection.lastCrossfadeKey)
        XCTAssertEqual(SoundSection.toggledCrossfade(defaults), 4)
    }

    /// The slider of Ascolti → Suono tells where it stood before a move and after it.
    func testTheSliderIsRememberedToo() throws {
        let defaults: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: "sonance-fade-\(UUID().uuidString)"))
        // From 8 s to "Spenta": 8 before the move, 0 after it.
        SoundSection.rememberCrossfade(8, defaults)
        SoundSection.rememberCrossfade(0, defaults)
        XCTAssertEqual(SoundSection.toggledCrossfade(defaults), 8)
        // From "Spenta" to 3 s, then off by the sign and on again.
        SoundSection.rememberCrossfade(0, defaults)
        SoundSection.rememberCrossfade(3, defaults)
        defaults.set(3.0, forKey: SoundSection.crossfadeKey)
        XCTAssertEqual(SoundSection.toggledCrossfade(defaults), 0)
        defaults.set(0.0, forKey: SoundSection.crossfadeKey)
        XCTAssertEqual(SoundSection.toggledCrossfade(defaults), 3)
        SoundSection.rememberCrossfade(40, defaults)
        XCTAssertEqual(SoundSection.toggledCrossfade(defaults), SoundSection.maximumCrossfade)
    }
}
