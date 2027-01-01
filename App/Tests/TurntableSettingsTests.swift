import XCTest
@testable import Sonance

/// The motor of the deck (ADR 0050).
final class TurntableSettingsTests: XCTestCase {
    /// Whatever an earlier version left in the defaults.
    func testTheMotorIsFixed() {
        let defaults: UserDefaults = UserDefaults.standard
        let stored: [String: Any] = [
            "turntable.startSeconds": 3.0, "turntable.brakeSeconds": 0.0, "turntable.slip": true,
        ]
        let before: [String: Any] = stored.keys.reduce(into: [:]) { (found: inout [String: Any], key: String) in
            found[key] = defaults.object(forKey: key)
        }
        defer { for key: String in stored.keys { defaults.set(before[key], forKey: key) } }
        for (key, value) in stored { defaults.set(value, forKey: key) }
        XCTAssertEqual(TurntableSettings.start(), 0.6)
        XCTAssertEqual(TurntableSettings.brake(), 0.8)
        XCTAssertFalse(TurntableSettings.slip())
        XCTAssertEqual(TurntableSettings.speed, 1)
    }
}
