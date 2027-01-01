import CoreGraphics
import CoreText
import SonanceCore
import SwiftUI
import UIKit
import XCTest
@testable import Sonance

/// The app side of the splash (ADR 0061 #5, #12): the bundled script, the type as outlines, the finished picture. Times and
/// places are tested in SonanceCore.
@MainActor
final class SplashTests: XCTestCase {
    /// The canvas at its own size.
    private var place: SplashPlace { SplashPlace(size: CGSize(width: 390, height: 844)) }

    // MARK: Font

    func testTheScriptIsInTheBundleWithItsLicence() {
        XCTAssertNotNil(Bundle.main.url(forResource: BrandFont.scriptFileName, withExtension: nil))
        XCTAssertNotNil(Bundle.main.url(forResource: "OFL-Sacramento.txt", withExtension: nil))
    }

    func testCoreTextReadsTheScriptFromTheBundle() {
        let font: CTFont = BrandFont.scriptFont(size: 54)
        XCTAssertEqual(CTFontCopyPostScriptName(font) as String, "Sacramento-Regular")
        XCTAssertEqual(CTFontGetUnitsPerEm(font), 2048)
        XCTAssertEqual(CTFontGetAscent(font), 54 * 1905 / 2048, accuracy: 0.1)
    }

    func testTheScriptIsRegisteredByTheInfoPlist() {
        let files: [String]? = Bundle.main.object(forInfoDictionaryKey: "UIAppFonts") as? [String]
        XCTAssertEqual(files, [BrandFont.fileName, BrandFont.scriptFileName])
        XCTAssertNotNil(UIFont(name: "Sacramento-Regular", size: 20))
    }

    // MARK: Type

    func testTheMottoIsSetWhereTheLinesMeetIt() throws {
        let motto: SplashLettering = SplashLettering.motto
        XCTAssertFalse(motto.path.isEmpty)
        XCTAssertEqual(motto.bounds.midX, 195, accuracy: 2)
        XCTAssertEqual(motto.bounds.width, 200.6, accuracy: 4)
        let ink: CGRect = motto.path.boundingRect
        XCTAssertTrue(motto.bounds.insetBy(dx: -0.01, dy: -0.01).contains(ink), "\(motto.bounds) \(ink)")
        // The "p" goes under the baseline, the "L" stands on it.
        XCTAssertGreaterThan(ink.maxY, 615)
        XCTAssertLessThan(ink.minY, 575)
        let threadEnd: HandPoint = try XCTUnwrap(SplashGeometry.thread.last)
        XCTAssertGreaterThan(threadEnd.x, Double(ink.minX))
        let lineStart: HandPoint = try XCTUnwrap(SplashGeometry.lineOut.first)
        XCTAssertEqual(lineStart.x, Double(ink.maxX), accuracy: 12)
    }

    func testTheWordmarkIsBetweenTheMarkAndTheMotto() {
        let wordmark: SplashLettering = SplashLettering.wordmark
        let ink: CGRect = wordmark.path.boundingRect
        XCTAssertEqual(ink.midX, 195, accuracy: 3)
        XCTAssertGreaterThan(ink.minY, 400)
        XCTAssertLessThan(ink.maxY, 462)
        XCTAssertLessThan(ink.maxY, SplashLettering.motto.path.boundingRect.minY)
    }

    // MARK: Picture

    func testNothingIsDrawnAtFirst() {
        let state: SplashState = SplashTimeline.state(at: 0)
        let pieces: [Path] = [
            place.thread(state), place.motto(state), place.lineOut(state), place.groove(state), place.ring(state),
            place.dot(state), place.wordmark(state),
        ]
        for piece: Path in pieces {
            XCTAssertTrue(piece.isEmpty)
        }
    }

    func testTheFinishedPictureIsWhole() {
        let state: SplashState = SplashTimeline.state(at: MotionToken.SplashLine.limit)
        XCTAssertEqual(state, SplashState.finished)
        let mark: CGRect = CGRect(x: 95, y: 150, width: 200, height: 200)
        for piece: Path in [place.groove(state), place.ring(state), place.dot(state)] {
            XCTAssertFalse(piece.isEmpty)
            XCTAssertTrue(mark.contains(piece.boundingRect), "\(piece.boundingRect)")
        }
        XCTAssertEqual(place.dot(state).boundingRect.midX, 95 + 511 * 200 / 1024, accuracy: 0.5)
        XCTAssertEqual(place.lineOut(state).boundingRect.minY, 249, accuracy: 0.5)
        XCTAssertGreaterThan(place.thread(state).boundingRect.minY, 575, "the thread is pulled away")
        XCTAssertFalse(place.wordmark(state).isEmpty)
        // The wipe hides nothing of the motto any more.
        let ink: CGRect = place.motto(state).boundingRect
        let wipe: Path = place.wipe(state)
        let corners: [CGPoint] = [
            CGPoint(x: ink.minX, y: ink.minY), CGPoint(x: ink.maxX, y: ink.minY), CGPoint(x: ink.minX, y: ink.maxY),
            CGPoint(x: ink.maxX, y: ink.maxY),
        ]
        for corner: CGPoint in corners {
            XCTAssertTrue(wipe.contains(corner), "\(corner)")
        }
    }

    /// The ring grows out of the same outlines it ends with: no jump when the pen arrives.
    func testTheLastPartOfALineIsTheWholeLine() {
        var state: SplashState = SplashState.finished
        let whole: CGRect = place.ring(state).boundingRect
        state.ring = 0.999_999
        let almost: CGRect = place.ring(state).boundingRect
        XCTAssertEqual(almost.minX, whole.minX, accuracy: 0.1)
        XCTAssertEqual(almost.maxY, whole.maxY, accuracy: 0.1)
    }
}
