import CoreGraphics
import SonanceCore
import SwiftUI
import UIKit
import XCTest
@testable import Sonance

/// The SwiftUI side of the hand line (ADR 0061) and the accent of the record kept between launches.
@MainActor
final class HandDesignTests: XCTestCase {
    private func assertNear(_ first: OKLCH, _ second: OKLCH, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(first.l, second.l, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(first.c, second.c, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(first.h, second.h, accuracy: 1e-9, file: file, line: line)
    }

    // MARK: The saved record

    func testTheRecordSurvivesSaveAndLoad() throws {
        let suite: String = "sonance-theme-tests-\(UUID().uuidString)"
        let defaults: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let covers: [OKLCH?] = [
            OKLCH(l: 0.5, c: 0.12, degrees: 250),  // a colour
            OKLCH(l: 0.95, c: 0.01, degrees: 80),  // white
            OKLCH(l: 0.1, c: 0.01, degrees: 80),  // black
            nil,
        ]
        for cover: OKLCH? in covers {
            let press: RecordPress = HousePress.press(cover: cover)
            let values: [Double] = ThemeStore.encode(press)
            XCTAssertEqual(values.first, 2)
            defaults.set(values, forKey: ThemeStore.pressingKey)
            // Also through a backup: the whitelist must let it pass.
            let carried: BackupSettingsDocument = BackupSettings.currentDocument(defaults)
            XCTAssertEqual(carried.numberLists[ThemeStore.pressingKey], values)
            let loaded: [Double]? = defaults.array(forKey: ThemeStore.pressingKey) as? [Double]
            let decoded: RecordPress = try XCTUnwrap(ThemeStore.decode(loaded))
            XCTAssertEqual(decoded.kind, press.kind)
            XCTAssertEqual(decoded.isLight, press.isLight)
            assertNear(decoded.body, press.body)
            assertNear(decoded.accent, press.accent)
        }
    }

    /// Build 66 and its backups: [1, dominant l c h, accents...], or [0] for the classic black record.
    func testTheOldFormatStillGivesARecord() throws {
        let dominant: OKLCH = OKLCH(l: 0.5, c: 0.12, h: 4)
        let old: [Double] = [1, 0.5, 0.12, 4, 0.7, 0.1, 2, 0.6, 0.05, 1]
        let decoded: RecordPress = try XCTUnwrap(ThemeStore.decode(old))
        XCTAssertEqual(decoded, HousePress.press(cover: dominant))
        let black: RecordPress = try XCTUnwrap(ThemeStore.decode([0]))
        XCTAssertEqual(black, HousePress.press(cover: nil))
    }

    func testBrokenValuesAreIgnored() {
        let broken: [[Double]] = [
            [], [3], [1], [1, 0.5, 0.1], [1, 0.5, 0.1, 2, 0.3], [1, .nan, 0.1, 2], [2], [2, 0, 0.5, 0.1, 1, 0.7, 0.1, 1],
            [2, 9, 0.5, 0.1, 1, 0.7, 0.1, 1, 0], [2, 0, 0.5, 0.1, 1, 7, 0.1, 1, 0],
        ]
        for values: [Double] in broken {
            XCTAssertNil(ThemeStore.decode(values), "\(values)")
        }
        XCTAssertNil(ThemeStore.decode(nil))
    }

    func testTheAccentFollowsTheRecordAndNoRecordIsNotte() {
        let store: ThemeStore = ThemeStore.shared
        defer { store.setRecord(nil) }
        let press: RecordPress = HousePress.press(cover: OKLCH(l: 0.5, c: 0.12, degrees: 250))
        store.setRecord(press)
        XCTAssertEqual(store.colors.palette, Themes.record(accent: press.accent))
        XCTAssertNotEqual(store.colors.palette, Themes.notte)
        store.setRecord(nil)
        XCTAssertEqual(store.colors.palette, Themes.notte)
        XCTAssertNil(UserDefaults.standard.object(forKey: ThemeStore.pressingKey))
    }

    // MARK: Paths

    func testEveryGlyphIsInsideItsGrid() {
        let grid: CGRect = CGRect(x: 0, y: 0, width: 24, height: 24)
        let allowed: CGRect = grid.insetBy(dx: -0.7, dy: -0.7)
        for glyph: Glyph in Glyph.allCases {
            let path: Path = GlyphShape(glyph: glyph).path(in: grid)
            XCTAssertFalse(path.isEmpty, glyph.rawValue)
            XCTAssertTrue(allowed.contains(path.boundingRect), "\(glyph.rawValue): \(path.boundingRect)")
        }
        let heart: Path = HeartFillShape().path(in: grid)
        XCTAssertFalse(heart.isEmpty)
        XCTAssertTrue(allowed.contains(heart.boundingRect), "\(heart.boundingRect)")
    }

    /// What the menus and the bars show: an image of our drawing that takes the colour of its control, drawn once.
    func testAGlyphBecomesATemplateImage() throws {
        for glyph: Glyph in Glyph.allCases {
            let image: UIImage = GlyphImages.template(glyph, side: 24)
            XCTAssertEqual(image.renderingMode, UIImage.RenderingMode.alwaysTemplate, glyph.rawValue)
            XCTAssertEqual(image.size, CGSize(width: 24, height: 24), glyph.rawValue)
            XCTAssertTrue(image === GlyphImages.template(glyph, side: 24), "\(glyph.rawValue) is drawn twice")
        }
        // Ink and room around it: a pixel in the middle of play is full, the corner is empty.
        let play: CGImage = try XCTUnwrap(GlyphImages.template(.play, side: 24).cgImage)
        XCTAssertGreaterThan(try alpha(of: play, x: 0.5, y: 0.5), 0.95)
        XCTAssertLessThan(try alpha(of: play, x: 0.02, y: 0.02), 0.05)
    }

    private func alpha(of image: CGImage, x: CGFloat, y: CGFloat) throws -> Double {
        let space: CGColorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context: CGContext = try XCTUnwrap(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let width: CGFloat = CGFloat(image.width)
        let height: CGFloat = CGFloat(image.height)
        context.draw(image, in: CGRect(x: -x * width, y: -(1 - y) * height, width: width, height: height))
        let data: UnsafeMutableRawPointer = try XCTUnwrap(context.data)
        return Double(data.load(fromByteOffset: 3, as: UInt8.self)) / 255
    }

    /// Fitted and centred in a rectangle of another shape.
    func testAGlyphIsCentredInAWideRectangle() {
        let small: CGRect = GlyphShape(glyph: .add).path(in: CGRect(x: 0, y: 0, width: 24, height: 24)).boundingRect
        let wide: CGRect = GlyphShape(glyph: .add).path(in: CGRect(x: 10, y: 0, width: 148, height: 48)).boundingRect
        XCTAssertEqual(wide.width, small.width * 2, accuracy: 0.01)
        XCTAssertEqual(wide.minX, 10 + 50 + small.minX * 2, accuracy: 0.01)
        XCTAssertEqual(wide.minY, small.minY * 2, accuracy: 0.01)
    }

    func testTheMarkHasBothItsParts() {
        let allowed: CGRect = CGRect(x: 0, y: 0, width: 1024, height: 1024)
        for path: Path in [BrandMarkPaths.groove, BrandMarkPaths.ring] {
            XCTAssertFalse(path.isEmpty)
            XCTAssertTrue(allowed.contains(path.boundingRect), "\(path.boundingRect)")
        }
    }

    func testAStrokeDrawsOnlyItsPart() {
        let box: CGSize = CGSize(width: 22, height: 6)
        let rect: CGRect = CGRect(origin: .zero, size: box)
        let whole: Path = HandStrokeShape(GlyphLibrary.tabUnderline, box: box).path(in: rect)
        let half: Path = HandStrokeShape(GlyphLibrary.tabUnderline, box: box, from: 0, to: 0.5).path(in: rect)
        let nothing: Path = HandStrokeShape(GlyphLibrary.tabUnderline, box: box, from: 0, to: 0).path(in: rect)
        XCTAssertFalse(whole.isEmpty)
        XCTAssertLessThan(half.boundingRect.width, whole.boundingRect.width * 0.7)
        XCTAssertTrue(nothing.isEmpty)
    }
}
