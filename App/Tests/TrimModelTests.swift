import Foundation
import SonanceCore
import XCTest
@testable import Sonance

/// Slice 10.6b (ADR 0064): the page "Taglia" without its views. Everything around it is invented: no file reaches the
/// player, no engine is created (see `GuestTests`). The rules of a cut: `TrackTrimTests`; the strips: `TrimStripTests`.
@MainActor
final class TrimModelTests: XCTestCase {
    @MainActor private final class SoundFake: TrimSound {
        var onEnd: (@MainActor (TrimSoundEnd) -> Void)?
        var place: Double?
        var played: [ClosedRange<Double>] = []
        var isClosed: Bool = false

        func play(_ url: URL, from: Double, to: Double) {
            played.append(from...to)
            place = from
        }

        func stop() { place = nil }
        func close() { isClosed = true }
    }

    @MainActor private final class World {
        let sound: SoundFake = SoundFake()
        var stored: TrackTrim? = .whole
        var file: URL? = URL.temporaryDirectory.appending(path: "invented", directoryHint: .notDirectory)
        var reading: TrimReading? = TrimReading(rms: World.song, seconds: 60)
        var isBlocked: Bool = false
        var canStore: Bool = true
        var saved: [TrackTrim] = []
        /// In the order it happened.
        var told: [String] = []
        var isPlaying: Bool = false
        var quieted: Int = 0
        var resumed: Int = 0
        var timerRuns: Bool = false
        /// The timer is in its fade: a pause turns it off.
        var timerFades: Bool = false
        var ticks: Int = 0

        /// One minute: 3 s of silence, music, 5 s of silence.
        static let song: [Float] = (0..<600).map { (index: Int) -> Float in index < 30 || index >= 550 ? 0 : 0.2 }

        var environment: TrimEnvironment {
            let read: TrimReading? = reading
            return TrimEnvironment(
                stored: { (_: TrackRow) async -> TrackTrim? in self.stored },
                file: { (_: TrackRow) -> URL? in self.file },
                measure: { (_: URL) async throws -> TrimReading in
                    guard let read: TrimReading = read else { throw CocoaError(.fileReadCorruptFile) }
                    return read
                },
                makeSound: { () -> any TrimSound in self.sound },
                isBlocked: { () -> Bool in self.isBlocked },
                store: { (_: Int64, trim: TrackTrim) async throws -> Void in
                    guard self.canStore else { throw CocoaError(.fileWriteUnknown) }
                    self.saved.append(trim)
                    self.told.append("store")
                },
                changed: { (_: Int64, _: TrackTrim, _: TrackTrim) -> Void in self.told.append("changed") },
                quietMusic: { () -> Bool in
                    self.quieted += 1
                    if self.timerFades { self.timerRuns = false }
                    defer { self.isPlaying = false }
                    return self.isPlaying
                },
                resumeMusic: { () -> Void in self.resumed += 1 },
                sleepTimerRuns: { () -> Bool in self.timerRuns },
                tick: { () -> Void in self.ticks += 1 })
        }
    }

    private func row(fileMs: Int? = 60_000, trim: TrackTrim = .whole) -> TrackRow {
        TrackRow(id: 7, title: "Brano", artist: nil, durationMs: fileMs, sortKey: "brano", trim: trim)
    }

    private func opened(_ world: World, _ row: TrackRow) async -> TrimModel {
        let model: TrimModel = TrimModel(row: row, environment: world.environment)
        await model.open()
        return model
    }

    // MARK: Opening

    func testThePageStartsFromTheLibrarysCutAndOffersTheSilence() async {
        let world: World = World()
        let model: TrimModel = TrimModel(row: row(), environment: world.environment)
        XCTAssertFalse(model.canListen, "nothing is read yet")
        await model.open()
        XCTAssertEqual(model.trim, .whole)
        XCTAssertFalse(model.canSave)
        XCTAssertTrue(model.canListen)
        XCTAssertEqual(model.wave.levels.count, 600)
        XCTAssertEqual(model.offeredSilence, TrackTrim(startMs: 2_900, endMs: 55_100))
        XCTAssertEqual(world.quieted, 0, "opening the page leaves the music alone")
        model.removeSilence()
        XCTAssertEqual(model.trim, TrackTrim(startMs: 2_900, endMs: 55_100))
        XCTAssertNil(model.offeredSilence)
        XCTAssertTrue(model.canSave)
        model.restore()
        XCTAssertFalse(model.canSave, "back to what is stored")
        XCTAssertNotNil(model.offeredSilence)
    }

    func testAnOldRowTakesTheCutOfTheLibrary() async {
        let world: World = World()
        world.stored = TrackTrim(startMs: 5_000, endMs: nil)
        let model: TrimModel = await opened(world, row())
        XCTAssertEqual(model.trim, TrackTrim(startMs: 5_000, endMs: nil))
        XCTAssertFalse(model.isChanged)
        model.restore()
        XCTAssertTrue(model.canSave)
    }

    func testATrackThatIsGoneCannotBeCut() async {
        let world: World = World()
        world.stored = nil
        let model: TrimModel = await opened(world, row())
        XCTAssertTrue(model.isGone)
        XCTAssertFalse(model.canListen)
        model.move(.start, to: 9_000)
        XCTAssertFalse(model.canSave)
    }

    func testWithoutItsFileATrackCanBeCutButNotHeard() async {
        let world: World = World()
        world.file = nil
        let model: TrimModel = await opened(world, row())
        XCTAssertTrue(model.isFileMissing)
        model.toggleTrial()
        XCTAssertNil(model.trial)
        XCTAssertTrue(world.sound.played.isEmpty)
        model.move(.start, to: 9_000)
        XCTAssertTrue(model.canSave)
    }

    func testAFileThatCannotBeReadLeavesAStraightLine() async {
        let world: World = World()
        world.reading = nil
        let model: TrimModel = await opened(world, row())
        XCTAssertEqual(model.wave, .flat)
        XCTAssertNil(model.offeredSilence)
        XCTAssertFalse(model.isFileMissing)
        XCTAssertTrue(model.canListen)
    }

    func testTheLengthComesFromTheFileWhenTheLibraryHasNone() async {
        let world: World = World()
        let model: TrimModel = TrimModel(row: row(fileMs: nil), environment: world.environment)
        XCTAssertNil(model.fileMs)
        await model.open()
        XCTAssertEqual(model.fileMs, 60_000)
        world.reading = TrimReading(rms: [0.1, 0.1], seconds: 0.2)
        let short: TrimModel = await opened(world, row(fileMs: nil))
        XCTAssertTrue(short.isTooShort)
    }

    // MARK: The finger

    func testAHandleKeepsTenSecondsAndChoosesItsSide() async {
        let model: TrimModel = await opened(World(), row())
        model.grab(.end, on: .whole)
        XCTAssertEqual(model.side, .end)
        XCTAssertEqual(model.grip, .whole)
        model.move(.end, to: 100)
        XCTAssertEqual(model.trim.endMs, 10_000)
        model.letGo()
        XCTAssertNil(model.grip)
        model.nudge(.end, by: TrackTrim.stepMs)
        XCTAssertEqual(model.trim.endMs, 10_100)
        model.nudge(.start, by: -TrackTrim.stepMs)
        XCTAssertNil(model.trim.startMs)
        XCTAssertEqual(model.side, .start)
    }

    /// Whatever the length, the first step back from the file's end is a cut, and a step forward takes it away.
    func testTheEndLeavesTheFilesEndByOneStep() async {
        for (fileMs, first) in [(60_000, 59_900), (60_049, 59_900), (60_050, 59_900), (60_060, 59_900), (60_099, 59_900)] {
            let model: TrimModel = await opened(World(), row(fileMs: fileMs))
            model.nudge(.end, by: -TrackTrim.stepMs)
            XCTAssertEqual(model.trim.endMs, first, "\(fileMs)")
            model.nudge(.end, by: TrackTrim.stepMs)
            XCTAssertNil(model.trim.endMs, "\(fileMs)")
        }
    }

    func testOnlyTheCloseStripTicksAndOnlyOnRoundSeconds() async {
        let world: World = World()
        let model: TrimModel = await opened(world, row())
        model.grab(.start, on: .whole)
        model.move(.start, to: 4_000)
        XCTAssertEqual(world.ticks, 0)
        model.grab(.start, on: .close)
        model.move(.start, to: 4_100)
        model.move(.start, to: 4_900)
        XCTAssertEqual(world.ticks, 0)
        model.move(.start, to: 5_000)
        XCTAssertEqual(world.ticks, 1)
        model.move(.start, to: 5_000)
        XCTAssertEqual(world.ticks, 1)
    }

    // MARK: The trial

    func testATrialPlaysTheFirstOrTheLastSecondsAndStopsWhenTheCutMoves() async {
        let world: World = World()
        world.stored = TrackTrim(startMs: 3_000, endMs: 50_000)
        let model: TrimModel = await opened(world, row())
        model.toggleTrial()
        XCTAssertEqual(model.trial, .start)
        XCTAssertEqual(world.sound.played, [3...8])
        XCTAssertEqual(model.trialPlace, 3)
        model.choose(.end)
        XCTAssertNil(model.trial, "the button is about the other side now")
        model.toggleTrial()
        XCTAssertEqual(world.sound.played, [3...8, 45...50])
        model.grab(.end, on: .close)
        XCTAssertEqual(model.trial, .end, "a touch is not a move")
        model.move(.end, to: 49_900)
        XCTAssertNil(model.trial)
        XCTAssertNil(world.sound.place)
        model.toggleTrial()
        world.sound.onEnd?(.finished)
        XCTAssertNil(model.trial)
    }

    func testTheMusicIsAskedOnceAndComesBack() async {
        let world: World = World()
        world.isPlaying = true
        let model: TrimModel = await opened(world, row())
        model.toggleTrial()
        model.toggleTrial()
        model.toggleTrial()
        XCTAssertEqual(world.quieted, 1)
        XCTAssertEqual(world.resumed, 0)
        model.close()
        XCTAssertEqual(world.resumed, 1)
        XCTAssertTrue(world.sound.isClosed)
        XCTAssertNil(model.trial)
        model.close()
        XCTAssertEqual(world.resumed, 1)
    }

    func testTheMusicStaysQuietWhenItWas() async {
        let silent: World = World()
        let first: TrimModel = await opened(silent, row())
        first.toggleTrial()
        first.close()
        XCTAssertEqual(silent.resumed, 0, "nothing was playing")

        let untouched: World = World()
        untouched.isPlaying = true
        await opened(untouched, row()).close()
        XCTAssertEqual(untouched.resumed, 0, "no trial, nothing to give back")

        let unplugged: World = World()
        unplugged.isPlaying = true
        let third: TrimModel = await opened(unplugged, row())
        third.toggleTrial()
        unplugged.sound.onEnd?(.unplugged)
        third.close()
        XCTAssertEqual(unplugged.resumed, 0, "not aloud")

        let asleep: World = World()
        asleep.isPlaying = true
        asleep.timerRuns = true
        let fourth: TrimModel = await opened(asleep, row())
        fourth.toggleTrial()
        asleep.timerRuns = false
        fourth.close()
        XCTAssertEqual(asleep.resumed, 0, "the sleep timer ran out")

        let awake: World = World()
        awake.isPlaying = true
        awake.timerRuns = true
        awake.timerFades = true
        let fifth: TrimModel = await opened(awake, row())
        fifth.toggleTrial()
        fifth.close()
        XCTAssertEqual(awake.resumed, 1, "the trial turned the fading timer off")
    }

    func testMusicStartedElsewhereHasTheWord() async {
        let world: World = World()
        world.isPlaying = true
        let model: TrimModel = await opened(world, row())
        model.toggleTrial()
        world.isPlaying = true
        model.musicStarted()
        XCTAssertNil(model.trial)
        model.close()
        XCTAssertEqual(world.resumed, 0, "it is already playing, or was paused again")
    }

    // MARK: Saving

    func testSavingWritesFirstAndTellsAfter() async {
        let world: World = World()
        let model: TrimModel = await opened(world, row())
        let early: Bool = await model.save()
        XCTAssertFalse(early, "nothing changed")
        model.move(.start, to: 2_000)
        let saved: Bool = await model.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(world.saved, [TrackTrim(startMs: 2_000, endMs: nil)])
        XCTAssertEqual(world.told, ["store", "changed"])
        XCTAssertFalse(model.canSave)
        XCTAssertFalse(model.isSaving)
    }

    func testABackupOrAFailureKeepsThePageOpen() async {
        let world: World = World()
        let model: TrimModel = await opened(world, row())
        model.move(.start, to: 2_000)
        world.isBlocked = true
        let blocked: Bool = await model.save()
        XCTAssertFalse(blocked)
        XCTAssertEqual(model.problem, .busy)
        world.isBlocked = false
        world.canStore = false
        let failed: Bool = await model.save()
        XCTAssertFalse(failed)
        XCTAssertEqual(model.problem, .failed)
        XCTAssertTrue(world.told.isEmpty)
        XCTAssertTrue(model.canSave, "the cut is still there to try again")
    }

    // MARK: Entry, words, demo

    func testWhichTracksOfferTheCut() {
        XCTAssertTrue(TrackTrimmer.canCut(row()))
        XCTAssertTrue(TrackTrimmer.canCut(row(fileMs: nil)), "the page reads the length")
        XCTAssertFalse(TrackTrimmer.canCut(row(fileMs: 10_000)))
        let guest: TrackRow = TrackRow(id: -5, title: "Ospite", artist: nil, durationMs: 60_000, sortKey: "ospite")
        XCTAssertFalse(TrackTrimmer.canCut(guest))
    }

    func testWords() {
        let file: Int = 252_000
        func said(_ start: Int?, _ end: Int?) -> String {
            TrimText.shorter(TrackTrim(startMs: start, endMs: end), fileMs: file).long
                .replacingOccurrences(of: "\u{00A0}", with: " ")
        }
        XCTAssertEqual(said(4_600, 235_900), "21 secondi in meno di 4:12")
        XCTAssertEqual(said(1_000, nil), "1 secondo in meno di 4:12")
        XCTAssertEqual(said(80_000, nil), "1:20 in meno di 4:12")
        XCTAssertEqual(
            TrimText.shorter(TrackTrim(startMs: 300, endMs: nil), fileMs: 252_500).long
                .replacingOccurrences(of: "\u{00A0}", with: " "), "3 decimi in meno di 4:12")
        XCTAssertEqual(TrimText.seconds(cutBy: TrackTrim(startMs: 4_700, endMs: 244_100), fileMs: file), 13)
        XCTAssertTrue(TrimText.spoken(ms: 4_600).hasSuffix(", 6 decimi"))
        XCTAssertTrue(TrimText.spoken(ms: 4_100).hasSuffix(", 1 decimo"))
        XCTAssertFalse(TrimText.spoken(ms: 4_000).contains("decim"))
    }

    func testTheDemosShapes() {
        XCTAssertNil(SilenceFinder.cut(rms: TrimDemo.rms(seconds: 252, isWhole: true), fileMs: 252_000))
        XCTAssertEqual(
            SilenceFinder.cut(rms: TrimDemo.rms(seconds: 252, isWhole: false), fileMs: 252_000),
            TrackTrim(startMs: 4_700, endMs: 244_100))
    }
}
