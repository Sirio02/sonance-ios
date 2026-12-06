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

    func testBackgroundModesAndMaintenanceTask() throws {
        let modes = try XCTUnwrap(info["UIBackgroundModes"] as? [String])
        XCTAssertTrue(modes.contains("audio"))
        XCTAssertTrue(modes.contains("processing"))
        let tasks = try XCTUnwrap(info["BGTaskSchedulerPermittedIdentifiers"] as? [String])
        XCTAssertTrue(tasks.contains(MaintenanceTask.identifier))
    }

    func testPortraitOnly() {
        XCTAssertEqual(info["UISupportedInterfaceOrientations"] as? [String], ["UIInterfaceOrientationPortrait"])
    }

    func testWidgetExtensionIsEmbedded() throws {
        let plugins = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let items = try FileManager.default.contentsOfDirectory(atPath: plugins.path(percentEncoded: false))
        XCTAssertTrue(items.contains("SonanceWidget.appex"), "embedded: \(items)")
    }
}
