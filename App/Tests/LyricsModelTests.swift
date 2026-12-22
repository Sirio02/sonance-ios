import Foundation
import SonanceCore
import SonanceData
import XCTest
@testable import Sonance

/// The lyrics of the player (slice 6.3-6.4). Every line is invented.
@MainActor
final class LyricsModelTests: XCTestCase {
    private func record(_ kind: LyricsKind, synced: String? = nil, plain: String? = nil) -> TrackLyricsRecord {
        return TrackLyricsRecord(kind: kind, synced: synced, plain: plain, askedAt: 0)
    }

    func testWhatIsShownForEachAnswer() {
        XCTAssertEqual(LyricsModel.content(of: record(.missing), durationMs: nil), .missing)
        XCTAssertEqual(LyricsModel.content(of: record(.removed), durationMs: nil), .removed)
        XCTAssertEqual(LyricsModel.content(of: record(.instrumental), durationMs: nil), .instrumental)
        XCTAssertEqual(LyricsModel.content(of: record(.plain, plain: "il faro"), durationMs: nil), .plain("il faro"))
        XCTAssertEqual(
            LyricsModel.content(of: record(.synced, synced: "[00:01.00]il faro", plain: "x"), durationMs: 9_000),
            .synced(LyricsTimeline(lines: [LyricLine(startMs: 1000, text: "il faro")], durationMs: 9_000)))
        XCTAssertEqual(
            LyricsModel.content(of: record(.synced, synced: "senza tempi", plain: "il faro"), durationMs: nil),
            .plain("il faro"), "a timed text without times falls back to the words")
        XCTAssertEqual(LyricsModel.content(of: record(.plain), durationMs: nil), .missing)
    }

    func testClosingTheLyricsLeavesFullScreenToo() {
        let model: LyricsModel = LyricsModel()
        model.setImmersive(true)
        XCTAssertFalse(model.isImmersive, "full screen belongs to open lyrics")
        model.toggle()
        model.setImmersive(true)
        XCTAssertTrue(model.isImmersive)
        model.toggle()
        XCTAssertFalse(model.isOpen)
        XCTAssertFalse(model.isImmersive)
    }

    func testTheSelfTestPutsTheUsersViewBack() {
        let model: LyricsModel = LyricsModel()
        model.toggle()
        model.beginSelfTest()
        XCTAssertFalse(model.isOpen, "the scratch steps need the whole disc")
        model.setTestTimeline(LyricsTimeline(lines: [LyricLine(startMs: 0, text: "prova")]))
        XCTAssertTrue(model.isOpen)
        XCTAssertNotNil(model.timeline)
        model.setTestTimeline(nil)
        XCTAssertFalse(model.isOpen)
        model.endSelfTest()
        XCTAssertTrue(model.isOpen)
        XCTAssertNil(model.timeline)
    }

    /// 2.01 s * 1000 is 2009.9999…: the line that starts at 2010 ms must be the active one.
    func testSecondsRoundToTheLineTheyCameFrom() {
        for hundredths: Int in 0..<6_000 {
            XCTAssertEqual(LyricsModel.milliseconds(Double(hundredths * 10) / 1000), hundredths * 10)
        }
    }

    func testTheScreenMayLockOnlyWhenNobodyNeedsIt() {
        var states: [Bool] = []
        let awake: KeepAwake = KeepAwake { (on: Bool) in states.append(on) }
        awake.set(true, for: .backup)
        awake.set(true, for: .lyrics)
        awake.set(false, for: .lyrics)
        XCTAssertEqual(states, [true], "the backup still needs it")
        awake.set(false, for: .lyrics)
        awake.set(false, for: .backup)
        XCTAssertEqual(states, [true, false])
    }

    func testTheLyricsSwitchNeedsTheOnlineOneOnly() throws {
        let suite: String = "lyrics-\(UUID().uuidString)"
        let defaults: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: RecognitionSettings.musicBrainzKey)
        XCTAssertTrue(RecognitionSettings.current(defaults).useLyrics)
        defaults.set(false, forKey: RecognitionSettings.lyricsKey)
        XCTAssertFalse(RecognitionSettings.current(defaults).useLyrics)
    }
}
