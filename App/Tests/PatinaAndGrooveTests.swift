import CoreGraphics
import Foundation
import QuartzCore
import SonanceCore
import XCTest
@testable import Sonance

/// The patina (I-05) and the locked groove (I-04) on the app's side: when the disc asks for the listens, when it is drawn
/// again, and what stops the groove. No sound is played here.
final class PatinaAndGrooveTests: XCTestCase {
    /// Stands for the library: how many listens, how long the answer takes, how often it was asked.
    @MainActor private final class Listens {
        var count: Int?
        var delay: Int
        private(set) var asked: Int = 0

        init(_ count: Int?, delay: Int = 0) {
            self.count = count
            self.delay = delay
        }

        func read() async -> Int? {
            asked += 1
            let answer: Int? = count
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            return answer
        }
    }

    @MainActor private final class World {
        var situation: LockedGrooveRules.Situation = LockedGrooveRules.Situation()
    }

    private func makeDefaults() throws -> UserDefaults {
        try XCTUnwrap(UserDefaults(suiteName: "sonance-patina-tests-\(UUID().uuidString)"))
    }

    private func track(_ id: Int64, title: String = "Strade di sale") -> DiscTrack {
        DiscTrack(trackID: id, albumID: 2, title: title, artist: "Le Gru Basse", coverFile: nil, palette: nil)
    }

    @MainActor
    private func model(_ listens: Listens, _ defaults: UserDefaults) -> DiscModel {
        DiscModel(lab: VinylLab(), defaults: defaults, listens: { (_: Int64) in await listens.read() })
    }

    @MainActor
    private func wait(until condition: @MainActor () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    // MARK: Patina

    func testRequestsAreCleanUnlessTold() {
        let clean: DiscRenderRequest = DiscModel.request(mode: .cover, track: track(1), side: "A")
        XCTAssertNil(clean.patina, "lock screen and postcard")
        let marked: DiscRenderRequest = DiscModel.request(mode: .cover, track: track(1), side: "A", patinaLevel: 3)
        XCTAssertEqual(marked.patina, DiscPatina(trackID: 1, level: 3))
        XCTAssertNotEqual(clean, marked, "the level is part of the texture cache key")
        XCTAssertNil(DiscModel.request(mode: .cover, track: nil, side: "A", patinaLevel: 3).patina)
    }

    @MainActor
    func testTheDiscTakesTheTrackWithItsMarksOnce() async throws {
        let listens: Listens = Listens(60)
        let disc: DiscModel = model(listens, try makeDefaults())
        disc.setTrack(track(1))
        await wait { disc.currentRequest.patina != nil }
        XCTAssertEqual(disc.currentRequest.patina?.level, DiscPatina.level(listens: 60))
        // More listens and other data of the same track: the marks stay as they are while it is on the disc.
        listens.count = 200
        disc.setTrack(track(1, title: "Strade di sale (dal vivo)"))
        XCTAssertEqual(disc.currentRequest.patina?.level, DiscPatina.level(listens: 60))
        XCTAssertEqual(listens.asked, 1)
    }

    /// The library answers late (it is still opening): nothing plays, so the marks still come.
    @MainActor
    func testALateAnswerIsUsedWhileNothingPlays() async throws {
        let listens: Listens = Listens(200, delay: 120)
        let disc: DiscModel = model(listens, try makeDefaults())
        disc.setTrack(track(1))
        XCTAssertNil(disc.currentRequest.patina)
        await wait { disc.currentRequest.patina != nil }
        XCTAssertEqual(disc.currentRequest.patina?.level, 6)
    }

    @MainActor
    func testTheNextTracksMarksAreReadyAtTheCrossing() async throws {
        let listens: Listens = Listens(33)
        let disc: DiscModel = model(listens, try makeDefaults())
        disc.prepare(track(2))
        await wait { listens.asked == 1 }
        try await Task.sleep(for: .milliseconds(50))
        disc.setTrack(track(2))
        XCTAssertEqual(disc.currentRequest.patina?.level, DiscPatina.level(listens: 33), "at once, no second read")
        XCTAssertEqual(listens.asked, 1)
    }

    @MainActor
    func testSwitchedOffOrSuspendedTheDiscIsClean() async throws {
        let defaults: UserDefaults = try makeDefaults()
        XCTAssertTrue(PatinaSource.isOn(defaults), "on by default")
        let listens: Listens = Listens(200)
        let disc: DiscModel = model(listens, defaults)
        disc.setTrack(track(1))
        await wait { disc.currentRequest.patina != nil }
        disc.suspendPatina(true)
        XCTAssertNil(disc.currentRequest.patina)
        disc.suspendPatina(false)
        await wait { disc.currentRequest.patina != nil }
        XCTAssertNotNil(disc.currentRequest.patina)
        defaults.set(false, forKey: PatinaSource.key)
        disc.patinaSettingChanged()
        XCTAssertNil(disc.currentRequest.patina)
        let asked: Int = listens.asked
        disc.setTrack(track(5))
        XCTAssertEqual(listens.asked, asked)
    }

    /// The marks change the vinyl and leave the label alone.
    func testMarksNeverTouchTheLabel() throws {
        let pixels: Int = 400
        func texture(_ level: Int) throws -> RGBAImage {
            let request: DiscRenderRequest = DiscModel.request(
                mode: .cover, track: track(3), side: "Lato A · 33⅓", patinaLevel: level)
            let image: CGImage = try XCTUnwrap(
                DiscArtwork.render(request, skin: StandardDiscSkin(), pixels: pixels).image)
            return try XCTUnwrap(CoverImage.rgbaImage(image))
        }
        let clean: RGBAImage = try texture(0)
        let worn: RGBAImage = try texture(6)
        var changedOnVinyl: Int = 0
        var changedOnLabel: Int = 0
        for y in 0..<pixels {
            for x in 0..<pixels {
                let offset: Int = (y * pixels + x) * 4
                if clean.pixels[offset] == worn.pixels[offset] { continue }
                let dx: Double = Double(x) + 0.5 - Double(pixels) / 2
                let dy: Double = Double(y) + 0.5 - Double(pixels) / 2
                let radius: Double = (dx * dx + dy * dy).squareRoot() / (Double(pixels) / 2)
                if radius < 0.335 { changedOnLabel += 1 } else { changedOnVinyl += 1 }
            }
        }
        XCTAssertEqual(changedOnLabel, 0)
        XCTAssertGreaterThan(changedOnVinyl, 100)
    }

    // MARK: Locked groove

    @MainActor
    private func makeGroove(_ world: World, _ disc: DiscModel) -> LockedGroove {
        let groove: LockedGroove = LockedGroove(
            situation: { (_: DiscModel) in world.situation }, makeSound: { (_: Double) in nil })
        groove.disc = disc
        return groove
    }

    @MainActor
    func testTheRecordTurnsUntilThePlayerStopsIt() throws {
        let disc: DiscModel = model(Listens(0), try makeDefaults())
        disc.drawnAngle = 1
        let groove: LockedGroove = makeGroove(World(), disc)
        groove.stop()
        XCTAssertFalse(groove.isActive)
        let now: Double = CACurrentMediaTime()
        XCTAssertNil(disc.audioAngle(engine: nil, at: now))
        groove.queueFinished()
        XCTAssertTrue(groove.isActive)
        let first: Double = try XCTUnwrap(disc.audioAngle(engine: nil, at: now + 1))
        let later: Double = try XCTUnwrap(disc.audioAngle(engine: nil, at: now + 1.45))
        XCTAssertEqual(DiscModel.wrap(later - first), Double.pi / 2, accuracy: 1e-6, "a quarter turn")
        groove.stop()
        XCTAssertFalse(groove.isActive)
        XCTAssertNil(disc.audioAngle(engine: nil, at: now + 2), "the angle is the audio's again")
    }

    @MainActor
    func testAHandStopsItAtOnce() throws {
        let disc: DiscModel = model(Listens(0), try makeDefaults())
        let groove: LockedGroove = makeGroove(World(), disc)
        groove.queueFinished()
        XCTAssertTrue(groove.isActive)
        disc.setGestureActive(true, for: self)
        XCTAssertFalse(groove.isActive)
        disc.setGestureActive(false, for: self)
        XCTAssertFalse(groove.isActive)
    }

    @MainActor
    func testItStopsAfterAMinuteOrWhenSomethingChanges() throws {
        let world: World = World()
        let disc: DiscModel = model(Listens(0), try makeDefaults())
        let groove: LockedGroove = makeGroove(world, disc)
        groove.queueFinished()
        groove.check(now: CACurrentMediaTime() + 50)
        XCTAssertTrue(groove.isActive)
        groove.check(now: CACurrentMediaTime() + 61)
        XCTAssertFalse(groove.isActive)

        groove.queueFinished()
        XCTAssertTrue(groove.isActive)
        world.situation.otherAudio = true
        groove.check(now: CACurrentMediaTime())
        XCTAssertFalse(groove.isActive)
        groove.queueFinished()
        XCTAssertFalse(groove.isActive, "another app plays")
        withExtendedLifetime(disc) {}  // the groove holds it weakly
    }

    func testTheSwitchIsOnByDefault() throws {
        let defaults: UserDefaults = try makeDefaults()
        XCTAssertTrue(LockedGroove.isOn(defaults))
        defaults.set(false, forKey: LockedGroove.key)
        XCTAssertFalse(LockedGroove.isOn(defaults))
    }

    func testTheSoundIsOneQuietBumpPerTurn() {
        let turn: [Float] = LockedGrooveSound.samples(turnSeconds: 1.8)
        XCTAssertEqual(turn.count, 79_380)
        let loudest: Float = turn.map { (value: Float) -> Float in abs(value) }.max() ?? 0
        XCTAssertEqual(20 * log10(Double(loudest)), -30, accuracy: 0.01)
        XCTAssertTrue(turn.prefix(30_000).allSatisfy { (value: Float) -> Bool in value == 0 })
        XCTAssertTrue(turn.suffix(30_000).allSatisfy { (value: Float) -> Bool in value == 0 })
        XCTAssertEqual(LockedGrooveSound.wav(turn).count, 44 + 2 * turn.count)
        XCTAssertEqual(LockedGrooveSound.samples(turnSeconds: 0), [])
    }
}
