import UIKit
import XCTest
@testable import Sonance

/// The host app's Info.plist and bundle: what Sideloadly and iOS rely on (ADR 0006, 0013, 0014, 0023).
final class AppBundleTests: XCTestCase {
    private var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }

    /// CFBundleVersion is a plain positive integer (the Build IPA run number, ADR 0023): Diagnostics
    /// and the reinstall detection (ExitMarker) compare it as the build.
    func testBuildNumberIsAPositiveInteger() throws {
        let build = try XCTUnwrap(info["CFBundleVersion"] as? String)
        let number = try XCTUnwrap(Int(build), "CFBundleVersion must be an integer, got \(build)")
        XCTAssertGreaterThan(number, 0)
    }

    func testBundleIdentifierIsTheFixedOne() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "io.github.sirio02.sonance")
    }

    /// Audio only: nothing wakes the app by itself.
    func testAudioIsTheOnlyBackgroundMode() throws {
        XCTAssertEqual(info["UIBackgroundModes"] as? [String], ["audio"])
        XCTAssertNil(info["BGTaskSchedulerPermittedIdentifiers"])
    }

    /// Italian only (slice 10.1), whatever the language of the phone.
    func testItalianIsTheOnlyLanguage() {
        XCTAssertEqual(Bundle.main.localizations.filter { $0 != "Base" }, ["it"])
        XCTAssertEqual(Bundle.main.developmentLocalization, "it")
        XCTAssertNil(info["UIPrefersShowingLanguageSettings"])
    }

    /// Without these two iOS refuses the television on the home network in silence (ADR 0070).
    func testLooksForTheTelevisionOnly() throws {
        XCTAssertEqual(info["NSBonjourServices"] as? [String], ["_sonance-tv._tcp"])
        let reason = try XCTUnwrap(info["NSLocalNetworkUsageDescription"] as? String)
        XCTAssertFalse(reason.isEmpty)
    }

    func testPortraitOnly() {
        XCTAssertEqual(info["UISupportedInterfaceOrientations"] as? [String], ["UIInterfaceOrientationPortrait"])
    }
}
