import Foundation
import SonanceCore
import SonanceData

/// A manual playlist as the lists show it (ADR 0048 #6).
struct PlaylistTile: Identifiable, Sendable, Equatable {
    let id: Int64
    let name: String
    /// The user's picture in `Covers/`; nil for the collage.
    let coverFile: String?
    let trackCount: Int
    let durationMs: Int
    /// Covers of its first albums, at most four.
    let collage: [String]

    init(id: Int64, name: String, coverFile: String? = nil, trackCount: Int, durationMs: Int, collage: [String] = []) {
        self.id = id
        self.name = name
        self.coverFile = coverFile
        self.trackCount = trackCount
        self.durationMs = durationMs
        self.collage = collage
    }

    /// `coverExists`: a phone restored from iCloud has the database but not the pictures, so the collage shows.
    init(_ record: PlaylistRecord, coverExists: Bool = true) {
        self.init(
            id: record.id, name: record.name, coverFile: coverExists ? record.coverFile : nil,
            trackCount: record.trackCount, durationMs: Int(record.durationMs), collage: record.collage)
    }
}

/// An automatic playlist in the section (ADR 0048 #5).
struct AutoPlaylistTile: Identifiable, Sendable, Equatable {
    let playlist: AutoPlaylist
    let trackCount: Int
    let collage: [String]

    var id: String { return playlist.rawValue }
}

extension AutoPlaylist {
    var title: String {
        switch self {
        case .recentlyPlayed: return String(localized: "Ascoltati di recente")
        case .mostPlayed: return String(localized: "Più ascoltati")
        case .favorites: return String(localized: "Preferiti")
        case .thisYear: return String(localized: "Dell'anno")
        case .favoriteArtists: return String(localized: "Artisti preferiti")
        case .recentlyAdded: return String(localized: "Appena aggiunti")
        case .neverPlayed: return String(localized: "Mai ascoltati")
        }
    }

    /// What is in the list. The numbers are the limits of ADR 0048.
    var criterion: String {
        switch self {
        case .recentlyPlayed: return String(localized: "Gli ultimi 50 brani che hai ascoltato, dal più recente.")
        case .mostPlayed: return String(localized: "I 50 brani che hai ascoltato più volte.")
        case .favorites: return String(localized: "I brani con «Mi piace», dal più recente.")
        case .thisYear: return String(localized: "I 50 brani più ascoltati dal 1º gennaio.")
        case .favoriteArtists: return String(localized: "Brani dei 5 artisti che ascolti e apprezzi di più.")
        case .recentlyAdded: return String(localized: "Gli ultimi 50 brani importati.")
        case .neverPlayed: return String(localized: "I brani che non hai ancora ascoltato, al massimo 100.")
        }
    }

    /// What will fill the list, while it has no track.
    var emptyHint: String {
        switch self {
        case .recentlyPlayed, .mostPlayed, .thisYear:
            return String(localized: "Ascolta un brano per almeno 30 secondi: comparirà qui.")
        case .favorites: return String(localized: "Tocca «Mi piace» su un brano: comparirà qui.")
        case .favoriteArtists:
            return String(localized: "Ascolta i tuoi brani e usa «Mi piace»: qui troverai gli artisti che preferisci.")
        case .recentlyAdded: return String(localized: "Importa dei brani dalla Home: compariranno qui.")
        case .neverPlayed: return String(localized: "Qui compaiono i brani che non hai ancora ascoltato.")
        }
    }
}

enum PlaylistName {
    static let maxLength: Int = 100

    /// The name to store; nil when nothing is left of it.
    static func clean(_ text: String) -> String? {
        let trimmed: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(PlaylistName.maxLength))
    }
}

enum PlaylistClock {
    /// 1 January 00:00 of the year of `now`, in the user's calendar.
    static func yearStart(now: Int64, calendar: Calendar = Calendar.current) -> Int64 {
        let date: Date = Date(timeIntervalSince1970: Double(now) / 1000)
        guard let year: DateInterval = calendar.dateInterval(of: .year, for: date) else { return 0 }
        return Int64((year.start.timeIntervalSince1970 * 1000).rounded())
    }
}

enum PlaylistCollage {
    /// The first four different covers.
    static func covers(of files: [String?]) -> [String] {
        var result: [String] = []
        for case let file? in files where !result.contains(file) {
            result.append(file)
            if result.count == 4 { break }
        }
        return result
    }

    /// Four covers make a collage; with fewer, the first one alone.
    static func shown(_ covers: [String]) -> [String] {
        return Array(covers.prefix(covers.count >= 4 ? 4 : 1))
    }
}
