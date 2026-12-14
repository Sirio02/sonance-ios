import Foundation
import SonanceCore

/// Invented in-memory library for UI tests and screenshots (`-library.demo 1`, or `empty`): no store, no files, no
/// real names. Albums 2 and 5 carry a palette; none has a cover file, so the blank vinyl shows.
enum LibraryDemo {
    enum Mode: Sendable {
        case full
        case empty
    }

    static let key: String = "library.demo"

    static let mode: Mode? = {
        guard let raw: String = UserDefaults.standard.string(forKey: LibraryDemo.key) else { return nil }
        switch raw {
        case "", "0", "false": return nil
        case "empty": return .empty
        default: return .full
        }
    }()

    private struct Album {
        let id: Int64
        let title: String
        let artistID: Int64
        let year: Int
        let palette: PressingPalette?
    }

    private static let artistNames: [Int64: String] = [
        1: "Lumen Quartet", 2: "Marea Alta", 3: "Orsa Minore", 4: "Velluto Blu", 5: "Piccolo Faro",
    ]

    private static let albums: [Album] = [
        Album(id: 1, title: "Notti di cartone", artistID: 1, year: 1998, palette: nil),
        Album(
            id: 2, title: "Mappe d'estate", artistID: 2, year: 2004,
            palette: PressingPalette(
                kind: .pressing, dominant: OKLCH(l: 0.62, c: 0.13, h: 0.9), disc: OKLCH(l: 0.30, c: 0.07, h: 0.9),
                accents: [OKLCH(l: 0.72, c: 0.14, h: 0.9), OKLCH(l: 0.60, c: 0.10, h: 1.3)])),
        Album(id: 3, title: "Fiori di carta", artistID: 3, year: 2011, palette: nil),
        Album(id: 4, title: "Radio lontane", artistID: 4, year: 2016, palette: nil),
        Album(
            id: 5, title: "Stanza 12", artistID: 5, year: 2019,
            palette: PressingPalette(
                kind: .pressing, dominant: OKLCH(l: 0.58, c: 0.12, h: 4.2), disc: OKLCH(l: 0.28, c: 0.06, h: 4.2),
                accents: [OKLCH(l: 0.70, c: 0.13, h: 4.2), OKLCH(l: 0.62, c: 0.10, h: 3.6)])),
        Album(id: 6, title: "Sale e vento", artistID: 1, year: 2022, palette: nil),
    ]

    private static let firstWords: [String] = [
        "Aurora", "Brezza", "Cenere", "Dune", "Eco", "Falò", "Giada", "Luna", "Miele", "Nebbia",
    ]
    private static let secondWords: [String] = [
        "di marzo", "sul mare", "d'argento", "in fiore", "lontana", "di vetro",
    ]

    /// 60 tracks: 10 per album, ids 1...60 (a higher id is newer). Album 3 has two discs.
    private static let base: [(id: Int64, title: String, album: Album, number: Int, disc: Int)] = {
        var result: [(id: Int64, title: String, album: Album, number: Int, disc: Int)] = []
        for index: Int in 0..<60 {
            let album: Album = albums[index / 10]
            let position: Int = index % 10
            let twoDiscs: Bool = album.id == 3
            let title: String = firstWords[position] + " " + secondWords[index / 10]
            result.append(
                (
                    id: Int64(index + 1), title: title, album: album,
                    number: twoDiscs ? (position % 5) + 1 : position + 1, disc: twoDiscs && position >= 5 ? 2 : 1
                ))
        }
        return result
    }()

    /// The demo rows in the order of `sort` (all the rows; the `empty` mode has none).
    static func rows(sort: TrackSortChoice) -> [TrackRow] {
        guard mode == .full else { return [] }
        var rows: [TrackRow] = base.map { (item: (id: Int64, title: String, album: Album, number: Int, disc: Int)) -> TrackRow in
            let artist: String = artistNames[item.album.artistID] ?? ""
            let key: String
            switch sort {
            case .artist: key = SearchKey.make(artist) + " " + SearchKey.make(item.title)
            case .title, .recent: key = SearchKey.make(item.title)
            }
            return TrackRow(
                id: item.id, title: item.title, artist: artist, albumID: item.album.id, albumTitle: item.album.title,
                durationMs: 150_000 + Int(item.id) * 7_300, trackNumber: item.number, discNumber: item.disc,
                coverFile: nil, sortKey: key, needsReview: item.id % 13 == 0, artistKey: SearchKey.make(artist))
        }
        switch sort {
        case .recent: rows.sort { (a: TrackRow, b: TrackRow) -> Bool in a.id > b.id }
        case .title, .artist: rows.sort { (a: TrackRow, b: TrackRow) -> Bool in a.sortKey < b.sortKey }
        }
        return rows
    }

    static func albumTiles() -> [AlbumTile] {
        guard mode == .full else { return [] }
        return albums.map { (album: Album) -> AlbumTile in
            AlbumTile(
                id: album.id, title: album.title, artist: artistNames[album.artistID], year: album.year,
                trackCount: 10, coverFile: nil, palette: album.palette)
        }
    }

    static func artistRows() -> [ArtistRow] {
        guard mode == .full else { return [] }
        return artistNames.keys.sorted().map { (id: Int64) -> ArtistRow in
            let count: Int = albums.filter { (album: Album) -> Bool in album.artistID == id }.count * 10
            return ArtistRow(id: id, name: artistNames[id] ?? "", trackCount: count)
        }
    }

    static func tracks(albumID: Int64) -> [TrackRow] {
        return rows(sort: .title).filter { (row: TrackRow) -> Bool in row.albumID == albumID }
    }

    static func albums(artistID: Int64) -> [AlbumTile] {
        let ids: Set<Int64> = Set(
            albums.filter { (album: Album) -> Bool in album.artistID == artistID }.map { (album: Album) -> Int64 in album.id })
        return albumTiles().filter { (tile: AlbumTile) -> Bool in ids.contains(tile.id) }
    }

    static func tracks(artistID: Int64) -> [TrackRow] {
        let ids: Set<Int64> = Set(albums(artistID: artistID).map { (tile: AlbumTile) -> Int64 in tile.id })
        return rows(sort: .title).filter { (row: TrackRow) -> Bool in
            row.albumID.map { (id: Int64) -> Bool in ids.contains(id) } ?? false
        }
    }
}
