import SonanceCore
import XCTest

final class PlaylistEmblemLibraryTests: XCTestCase {
    func testEveryEmblemIsDrawnInsideItsMargins() {
        // The same air around all seven: nothing of the emblem comes nearer than 18 to the edge.
        let allowed: ClosedRange<Double> = 18...(PlaylistEmblemLibrary.grid - 18)
        for playlist in AutoPlaylist.allCases {
            let emblem: PlaylistEmblem = PlaylistEmblemLibrary.emblem(playlist)
            XCTAssertFalse(emblem.mark.isEmpty, playlist.rawValue)
            XCTAssertFalse(emblem.spot.isEmpty, "\(playlist.rawValue): one warm part each")
            let polygons: [[HandPoint]] = PlaylistEmblem.outline(emblem.mark) + PlaylistEmblem.outline(emblem.spot)
            XCTAssertFalse(polygons.isEmpty, playlist.rawValue)
            for polygon in polygons {
                XCTAssertGreaterThan(HandLine.signedArea(polygon), 0, playlist.rawValue)
                for corner in polygon {
                    XCTAssertTrue(allowed.contains(corner.x) && allowed.contains(corner.y),
                                  "\(playlist.rawValue): \(corner.x), \(corner.y)")
                }
            }
        }
    }

    func testEveryBackgroundHasAThemeAndKeepsOnlyWhatShows() {
        let grid: Double = PlaylistEmblemLibrary.grid
        for playlist in AutoPlaylist.allCases {
            let emblem: PlaylistEmblem = PlaylistEmblemLibrary.emblem(playlist)
            let polygons: [[HandPoint]] = PlaylistEmblem.backgroundOutline(emblem.fields)
                + PlaylistEmblem.backgroundOutline(emblem.lines)
            XCTAssertFalse(polygons.isEmpty, playlist.rawValue)
            for polygon in polygons {
                XCTAssertGreaterThan(HandLine.signedArea(polygon), 0, playlist.rawValue)
                XCTAssertTrue(polygon.allSatisfy { (p: HandPoint) -> Bool in p.x.isFinite && p.y.isFinite })
                XCTAssertTrue(polygon.contains { (p: HandPoint) -> Bool in p.x >= 0 }, playlist.rawValue)
                XCTAssertTrue(polygon.contains { (p: HandPoint) -> Bool in p.x <= grid }, playlist.rawValue)
                XCTAssertTrue(polygon.contains { (p: HandPoint) -> Bool in p.y >= 0 }, playlist.rawValue)
                XCTAssertTrue(polygon.contains { (p: HandPoint) -> Bool in p.y <= grid }, playlist.rawValue)
            }
        }
    }

    func testTheEmblemReadsOnEveryColourUnderIt() {
        for playlist in AutoPlaylist.allCases {
            let colors: PlaylistCoverColors = PlaylistEmblemLibrary.emblem(playlist).colors
            for ground in colors.grounds {
                XCTAssertGreaterThanOrEqual(
                    Contrast.ratio(colors.mark, ground), Contrast.textMinimum, playlist.rawValue)
                XCTAssertGreaterThanOrEqual(
                    Contrast.ratio(colors.spot, ground), Contrast.textMinimum, playlist.rawValue)
            }
        }
    }

    func testNoTwoCoversShareAGround() {
        let grounds: Set<String> = Set(AutoPlaylist.allCases.map { (playlist: AutoPlaylist) -> String in
            PlaylistEmblemLibrary.emblem(playlist).colors.top.srgb.hex
        })
        XCTAssertEqual(grounds.count, AutoPlaylist.allCases.count)
        // The numbers of docs/DESIGN.md and of the contact sheet.
        XCTAssertEqual(PlaylistEmblemLibrary.emblem(.recentlyPlayed).colors.top.srgb.hex, "#153B44")
        XCTAssertEqual(PlaylistEmblemLibrary.emblem(.neverPlayed).colors.top.srgb.hex, "#2E344D")
    }
}
