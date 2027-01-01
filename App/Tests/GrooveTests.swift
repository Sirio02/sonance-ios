import CoreGraphics
import Foundation
import SonanceCore
import UIKit
import XCTest
@testable import Sonance

/// I-01 (ADR 0058) on the app's side: when the disc asks for the volume shape of a track, when it is drawn with
/// it, and what is drawn. The shape itself: `GrooveShapeTests`; reading it from a file: `GrooveProbeTests`.
@MainActor
final class GrooveTests: XCTestCase {
    /// Stands for the caches and the files.
    @MainActor private final class Shapes {
        /// How long a file takes, milliseconds.
        var delay: Int = 0
        var cached: Set<Int64> = [1, 2, 3]
        /// Shapes that are only in the files.
        var inFiles: Set<Int64> = []
        private(set) var asked: [Int64] = []
        private(set) var mayRead: [Bool] = []

        func read(_ id: Int64, _ allowed: Bool) async -> GrooveShape? {
            asked.append(id)
            mayRead.append(allowed)
            if cached.contains(id) { return GrooveTests.shape(id) }
            guard allowed else { return nil }
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            return inFiles.contains(id) ? GrooveTests.shape(id) : nil
        }
    }

    nonisolated private static func shape(_ id: Int64) -> GrooveShape? {
        GrooveShape(levels: [UInt8](repeating: UInt8(10 * abs(id)), count: 50), seconds: 200)
    }

    private func track(_ id: Int64) -> DiscTrack {
        DiscTrack(trackID: id, albumID: 2, title: "Strade di sale", artist: "Le Gru Basse", coverFile: nil, palette: nil)
    }

    /// No listens: a clean disc (`PatinaAndGrooveTests`).
    private func model(_ shapes: Shapes) -> DiscModel {
        DiscModel(
            lab: VinylLab(), listens: { (_: Int64) in 0 },
            shapes: { (id: Int64, allowed: Bool) in await shapes.read(id, allowed) })
    }

    private func wait(until condition: () -> Bool) async {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testTheNextTracksShapeIsReadyAtTheCrossing() async throws {
        let shapes: Shapes = Shapes()
        let disc: DiscModel = model(shapes)
        disc.setTrack(track(1))
        disc.prepare(track(2))
        await wait { shapes.asked == [1, 2] }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(disc.currentRequest.groove, Self.shape(1))
        disc.setTrack(track(2))
        XCTAssertEqual(disc.currentRequest.groove, Self.shape(2), "at once, no second read")
        XCTAssertEqual(shapes.asked, [1, 2])
    }

    /// A file that has to be read: the disc is drawn without waiting, then again. A track skipped meanwhile does not count.
    func testALateShapeIsForItsOwnTrackOnly() async throws {
        let shapes: Shapes = Shapes()
        shapes.delay = 1_500
        shapes.cached = []
        shapes.inFiles = [1, 3]
        let disc: DiscModel = model(shapes)
        disc.setTrack(track(1))
        try await Task.sleep(for: .milliseconds(20))
        disc.setTrack(track(3))
        disc.requestTexture(pixels: 256)
        XCTAssertNil(disc.currentRequest.groove)
        await wait { disc.image != nil }
        XCTAssertNotNil(disc.image, "drawn before the shape is there")
        XCTAssertNil(disc.nowRadius(), "no groove, no circle")
        await wait { disc.currentRequest.groove != nil }
        XCTAssertEqual(disc.currentRequest.groove, Self.shape(3))
    }

    func testTheCircleFollowsTheTrack() async throws {
        let disc: DiscModel = model(Shapes())
        var fraction: Double? = 0
        disc.nowFraction = { fraction }
        disc.requestTexture(pixels: 256)
        disc.setTrack(track(1))
        await wait { disc.nowRadius() != nil }
        XCTAssertEqual(disc.nowRadius(), GrooveShape.outerRadius)
        fraction = 1
        XCTAssertEqual(try XCTUnwrap(disc.nowRadius()), GrooveShape.innerRadius, accuracy: 1e-9)
        fraction = nil
        XCTAssertNil(disc.nowRadius())
        fraction = 0.5
        XCTAssertNotNil(disc.nowRadius())
        disc.setTrack(track(9))  // it has no shape
        XCTAssertNil(disc.currentRequest.groove)
        await wait { disc.nowRadius() == nil }
        XCTAssertNil(disc.nowRadius(), "the disc as always")
    }

    /// Tracks skipped faster than they are drawn: one render at a time, and only the newest of those that waited.
    func testTracksSkippedInARowAreNotAllDrawn() async throws {
        let shapes: Shapes = Shapes()
        shapes.cached = Set<Int64>(1...10)
        let lab: VinylLab = VinylLab()
        let disc: DiscModel = DiscModel(
            lab: lab, listens: { (_: Int64) in 0 },
            shapes: { (id: Int64, allowed: Bool) in await shapes.read(id, allowed) })
        disc.nowFraction = { 0.5 }
        disc.requestTexture(pixels: 512)
        for id: Int64 in 1...10 {
            disc.setTrack(track(id))
            try await Task.sleep(for: .milliseconds(5))
        }
        // The circle is there only when the disc shows the track that plays.
        await wait { disc.nowRadius() != nil }
        XCTAssertNotNil(disc.nowRadius(), "the last track is not on the disc")
        XCTAssertLessThan(lab.pressingCounters.renders, 10)
    }

    /// A memory warning: the texture of the next track, drawn ahead, goes; the disc on screen stays.
    func testAMemoryWarningDropsTheSpareTextures() async throws {
        let lab: VinylLab = VinylLab()
        let shapes: Shapes = Shapes()
        let disc: DiscModel = DiscModel(
            lab: lab, listens: { (_: Int64) in 0 },
            shapes: { (id: Int64, allowed: Bool) in await shapes.read(id, allowed) })
        disc.nowFraction = { 0.5 }
        disc.requestTexture(pixels: 256)
        disc.setTrack(track(1))
        disc.prepare(track(2))
        await wait { disc.nowRadius() != nil && lab.pressingCounters.preparedRenders > 0 }
        try await Task.sleep(for: .milliseconds(500))
        let image: CGImage = try XCTUnwrap(disc.image)
        let misses: Int = lab.pressingCounters.cacheMisses
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(disc.image === image)
        disc.setTrack(track(2))
        await wait { lab.pressingCounters.cacheMisses > misses }
        XCTAssertEqual(lab.pressingCounters.cacheMisses, misses + 1, "it was still in the cache")
        disc.setTrack(track(1))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(lab.pressingCounters.cacheMisses, misses + 1, "the disc on screen was dropped")
    }

    func testATrackWithoutAShapeIsNotAskedAgainAndTheNextOneIsStillRead() async throws {
        let shapes: Shapes = Shapes()
        let disc: DiscModel = model(shapes)
        disc.setTrack(track(9))
        disc.prepare(track(2))
        await wait { shapes.asked.count == 3 }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(shapes.asked, [9, 2, 9], "the caches for both, then the file")
        XCTAssertEqual(shapes.mayRead, [false, false, true])
        XCTAssertNil(disc.currentRequest.groove)
    }

    /// Another next track while the file of the current one is being read: it is not read again from the start.
    func testAFileIsReadOnceWhateverComesNext() async throws {
        let shapes: Shapes = Shapes()
        shapes.delay = 400
        shapes.cached = [2, 3]
        shapes.inFiles = [7]
        let disc: DiscModel = model(shapes)
        disc.setTrack(track(7))
        await wait { shapes.mayRead.contains(true) }
        disc.prepare(track(2))
        try await Task.sleep(for: .milliseconds(40))
        disc.prepare(track(3))
        await wait { disc.currentRequest.groove != nil }
        XCTAssertEqual(disc.currentRequest.groove, Self.shape(7))
        XCTAssertEqual(shapes.mayRead.filter { $0 }.count, 1)
        XCTAssertEqual(shapes.asked, [7, 7, 2, 3])
    }

    /// The next track may wait for its file for ever (a guest, no network): the one on the disc does not wait for it.
    func testTheTrackOnTheDiscTakesTheTurnOfTheNextOne() async throws {
        let shapes: Shapes = Shapes()
        shapes.delay = 60_000
        shapes.inFiles = [7]
        let disc: DiscModel = model(shapes)
        disc.setTrack(track(1))
        disc.prepare(track(8))
        await wait { shapes.mayRead.contains(true) }
        shapes.delay = 0
        disc.setTrack(track(7))
        await wait { disc.currentRequest.groove != nil }
        XCTAssertEqual(disc.currentRequest.groove, Self.shape(7))
    }

    /// The file of a guest may come after it was given up as the next track: the disc asks again when it takes it.
    func testAGuestIsAskedAgainWhenTheDiscTakesIt() async throws {
        let shapes: Shapes = Shapes()
        let disc: DiscModel = model(shapes)
        disc.setTrack(track(1))
        disc.prepare(track(-4))
        await wait { shapes.mayRead.contains(true) }
        try await Task.sleep(for: .milliseconds(50))
        shapes.inFiles = [-4]
        disc.setTrack(track(-4))
        await wait { disc.currentRequest.groove != nil }
        XCTAssertNotNil(disc.currentRequest.groove)
    }

    /// What the caches keep: a shape, or that the track is silent, so that its file is not read at every visit.
    func testWhatIsKeptOfATrack() throws {
        let shape: GrooveShape = try XCTUnwrap(Self.shape(4))
        XCTAssertEqual(GrooveSource.decode(GrooveSource.encode(shape, seconds: 200)), .shape(shape))
        XCTAssertEqual(GrooveSource.decode(GrooveSource.encode(nil, seconds: 12.5)), .silence)
        XCTAssertEqual(GrooveSource.decode(Data([1, 2])), .unknown)
        XCTAssertEqual(GrooveSource.decode(Data()), .unknown)
    }

    /// Two copies of a song give the same disc: it is still known whose groove it is.
    func testEqualTracksHaveTheirOwnGroove() throws {
        let one: DiscRenderRequest = DiscModel.request(track: track(1), groove: Self.shape(1))
        let two: DiscRenderRequest = DiscModel.request(track: track(2), groove: Self.shape(1))
        XCTAssertNotEqual(one, two)
        XCTAssertEqual(
            DiscModel.request(track: track(1)),
            DiscModel.request(track: track(2)), "without a groove one texture serves both")
    }

    func testTheSelfTestReadsNoFiles() async throws {
        let shapes: Shapes = Shapes()
        shapes.inFiles = [7]
        let disc: DiscModel = model(shapes)
        disc.suspendPatina(true)
        disc.setTrack(track(7))
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(shapes.mayRead, [false])
        disc.suspendPatina(false)
        await wait { disc.currentRequest.groove != nil }
        XCTAssertEqual(shapes.mayRead, [false, true])
        XCTAssertEqual(disc.currentRequest.groove, Self.shape(7))
    }

    /// The old disc is still on screen, sliding out: the circle does not jump to where the new track is.
    func testTheCircleStaysWhileTheOldDiscIsShown() async throws {
        let disc: DiscModel = model(Shapes())
        var fraction: Double = 0.7
        disc.nowFraction = { fraction }
        disc.requestTexture(pixels: 256)
        disc.setTrack(track(1))
        await wait { disc.nowRadius() != nil }
        let before: Double? = disc.nowRadius()
        disc.holdTextureChanges()
        disc.setTrack(track(2))
        fraction = 0
        XCTAssertEqual(disc.nowRadius(), before)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(disc.nowRadius(), before)
        disc.releaseTextureChanges()
        await wait { disc.nowRadius() == GrooveShape.outerRadius }
        XCTAssertEqual(disc.nowRadius(), GrooveShape.outerRadius)
    }

    /// Loud is lighter than quiet, on a coloured record, a black one and a white one; the label does not change. A white one is
    /// never lighter than its vinyl.
    func testTheTextureFollowsTheVolume() throws {
        let pixels: Int = 400
        let rms: [Float] = [Float](repeating: 0.02, count: 900) + [Float](repeating: 0.4, count: 900)
        let shape: GrooveShape = try XCTUnwrap(GrooveShape(rms: rms, seconds: 180))
        let orange: OKLCH = OKLCH(l: 0.55, c: 0.12, degrees: 40)
        let coloured: PressingPalette = PressingPalette(
            record: HousePress.press(cover: orange), dominant: orange, accents: [])
        let white: PressingPalette = PressingPalette.latte(dominant: OKLCH(l: 0.97, c: 0, h: 0))
        for palette: PressingPalette in [PressingPalette.classicBlack(), coloured, white] {
            func texture(_ groove: GrooveShape?) throws -> RGBAImage {
                let request = DiscRenderRequest(
                    source: .cover, palette: palette, coverFile: nil,
                    label: DiscLabelText(title: "Strade di sale", artist: "Le Gru Basse"),
                    groove: groove, grooveTrackID: groove == nil ? nil : 3)
                return try XCTUnwrap(CoverImage.rgbaImage(try XCTUnwrap(
                    DiscArtwork.render(request, skin: StandardDiscSkin(), pixels: pixels).image)))
            }
            let image: RGBAImage = try texture(shape)
            /// Mean of the red channel on a ring, `radius` in disc radii.
            func brightness(_ radius: Double) -> Double {
                let values: [Double] = (0..<360).map { (degree: Int) -> Double in
                    let angle: Double = Double(degree) * Double.pi / 180
                    let x: Int = Int(200 + cos(angle) * radius * 199)
                    let y: Int = Int(200 + sin(angle) * radius * 199)
                    return Double(image.pixels[(y * pixels + x) * 4])
                }
                return values.reduce(0, +) / 360
            }
            XCTAssertGreaterThan(brightness(0.5), brightness(0.85) + 15, palette.record.kind.rawValue)
            XCTAssertLessThan(brightness(0.5), palette.discColor.red * 255 + 60, palette.record.kind.rawValue)
            if palette.record.isLight {
                XCTAssertEqual(brightness(0.5), palette.discColor.red * 255, accuracy: 8)
            }
            let plain: RGBAImage = try texture(nil)
            for offset: Int in stride(from: (200 * pixels + 150) * 4, to: (200 * pixels + 250) * 4, by: 4) {
                XCTAssertEqual(image.pixels[offset], plain.pixels[offset])
            }
        }
    }
}
