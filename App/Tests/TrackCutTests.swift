import Foundation
import SonanceCore
import XCTest
@testable import Sonance

/// Slice 10.6b (ADR 0064), the app around a cut: rows, the place of the player, the disc. The rules: `TrackTrimTests`; the
/// sound: `PlaybackEngineTrimTests`. No file reaches the player here (it would create the engine, see `GuestTests`).
@MainActor
final class TrackCutTests: XCTestCase {
    @MainActor private final class Asked {
        var ids: [Int64] = []
    }

    private let cut: TrackTrim = TrackTrim(startMs: 5_000, endMs: 65_000)

    private func row(_ id: Int64, trim: TrackTrim = .whole) -> TrackRow {
        TrackRow(id: id, title: "Brano", artist: nil, durationMs: 200_000, sortKey: "brano", trim: trim)
    }

    func testARowShowsWhatPlaysAndKeepsTheFilesLength() {
        XCTAssertEqual(row(1).durationMs, 200_000)
        let short: TrackRow = row(1).with(trim: cut)
        XCTAssertEqual(short.durationMs, 60_000)
        XCTAssertEqual(short.fileMs, 200_000)
        XCTAssertEqual(short.with(palette: nil), short, "a new palette keeps the cut")
        XCTAssertEqual(short.with(trim: .whole), row(1))
        XCTAssertNil(TrackRow(id: 2, title: "Brano", artist: nil, sortKey: "", trim: cut).durationMs)
    }

    /// A player whose only track has no file: paused, with a place and no engine, as after a launch.
    private func waitingPlayer(at seconds: Double) async -> PlayerModel {
        let player: PlayerModel = PlayerModel()
        player.play([row(7)], startAt: 0)
        for _ in 0..<200 where player.wantsSound || player.nowPlaying == nil { try? await Task.sleep(for: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(50))
        player.seek(to: seconds)
        return player
    }

    func testThePlayerStaysAtTheSameMoment() async {
        let player: PlayerModel = await waitingPlayer(at: 42)
        XCTAssertNil(player.engine)
        XCTAssertEqual(player.currentTime, 42, accuracy: 0.001)
        player.trackCut(7, from: .whole, to: cut)
        XCTAssertEqual(player.currentTime, 37, accuracy: 0.001)
        XCTAssertEqual(player.currentDuration, 60, accuracy: 0.001)
        player.trackCut(7, from: cut, to: .whole)
        XCTAssertEqual(player.currentTime, 42, accuracy: 0.001)
        XCTAssertEqual(player.currentDuration, 200, accuracy: 0.001)
    }

    func testAMomentThatWasCutAwayStartsAgain() async {
        let player: PlayerModel = await waitingPlayer(at: 100)
        player.trackCut(7, from: .whole, to: cut)
        XCTAssertEqual(player.currentTime, 0)
        player.trackCut(8, from: .whole, to: cut)
        XCTAssertEqual(player.currentDuration, 60, accuracy: 0.001, "another track changes nothing here")
    }

    func testTheDiscAsksForTheGrooveOfTheCut() async {
        let asked: Asked = Asked()
        let disc: DiscModel = DiscModel(
            lab: VinylLab(), listens: { (_: Int64) in 0 },
            shapes: { (id: Int64, _: Bool) in
                asked.ids.append(id)
                return GrooveShape(levels: [UInt8](repeating: 9, count: 50 - asked.ids.count), seconds: 200)
            })
        func wait(_ count: Int) async {
            for _ in 0..<300 where asked.ids.count < count { try? await Task.sleep(for: .milliseconds(10)) }
            try? await Task.sleep(for: .milliseconds(50))
        }
        disc.setTrack(DiscTrack(row(1)))
        disc.prepare(DiscTrack(row(2)))
        await wait(2)
        XCTAssertEqual(disc.currentRequest.groove?.levels.count, 49)
        disc.setTrack(DiscTrack(row(1, trim: cut)))
        await wait(3)
        XCTAssertEqual(asked.ids, [1, 2, 1], "only the one that was cut")
        XCTAssertEqual(disc.currentRequest.groove?.levels.count, 47)
        disc.prepare(DiscTrack(row(2, trim: cut)))
        await wait(4)
        XCTAssertEqual(asked.ids, [1, 2, 1, 2])
    }
}
