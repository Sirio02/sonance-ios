import Foundation

// The records of "Scopri" (slice 8.0, ADR 0051). `DiscoverEntry` and `DiscoverSourceFile` are what the catalogue says,
// untouched; `DiscoverSummary` and `DiscoverRecord` are what `DiscoverRules` lets through.

/// One item of the catalogue as it is. The uploader's email and the reviews are never read.
public struct DiscoverEntry: Sendable, Equatable {
    public var id: String
    public var title: String?
    public var creators: [String]
    public var licenseURL: String?
    /// "2013-07-26", "2013" or nil.
    public var date: String?
    public var subjects: [String]
    public var collections: [String]
    /// Every file of the item, the generated ones too.
    public var totalBytes: Int64?

    public init(
        id: String, title: String?, creators: [String] = [], licenseURL: String? = nil, date: String? = nil,
        subjects: [String] = [], collections: [String] = [], totalBytes: Int64? = nil
    ) {
        self.id = id
        self.title = title
        self.creators = creators
        self.licenseURL = licenseURL
        self.date = date
        self.subjects = subjects
        self.collections = collections
        self.totalBytes = totalBytes
    }
}

/// One file of an item as it is.
public struct DiscoverSourceFile: Sendable, Equatable {
    /// Path inside the item.
    public var name: String
    /// "VBR MP3", "Flac", "JPEG".
    public var format: String
    /// Uploaded by the author; false when the site made it from another file.
    public var isOriginal: Bool
    /// The file it was made from.
    public var madeFrom: String?
    public var title: String?
    public var artist: String?
    /// "1", "01", "1/4".
    public var track: String?
    /// "264.71" or "04:29".
    public var length: String?
    public var bytes: Int64?

    public init(
        name: String, format: String, isOriginal: Bool = true, madeFrom: String? = nil, title: String? = nil,
        artist: String? = nil, track: String? = nil, length: String? = nil, bytes: Int64? = nil
    ) {
        self.name = name
        self.format = format
        self.isOriginal = isOriginal
        self.madeFrom = madeFrom
        self.title = title
        self.artist = artist
        self.track = track
        self.length = length
        self.bytes = bytes
    }
}

/// A record on a shelf or in the results.
public struct DiscoverSummary: Sendable, Equatable, Codable, Identifiable {
    public var id: String
    public var title: String
    public var artist: String
    /// The label's collection on the site, to mix the shelves; not a name to show.
    public var label: String?
    public var year: Int?
    public var license: CreativeCommonsLicense

    public init(
        id: String, title: String, artist: String, label: String? = nil, year: Int? = nil,
        license: CreativeCommonsLicense
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.label = label
        self.year = year
        self.license = license
    }
}

public struct DiscoverTrack: Sendable, Equatable, Codable {
    /// Path inside the item: what the download asks for.
    public var fileName: String
    public var title: String
    public var artist: String
    /// 1-based place on the record.
    public var number: Int
    public var seconds: Double?
    public var bytes: Int64

    public init(fileName: String, title: String, artist: String, number: Int, seconds: Double?, bytes: Int64) {
        self.fileName = fileName
        self.title = title
        self.artist = artist
        self.number = number
        self.seconds = seconds
        self.bytes = bytes
    }
}

/// A record with its tracks: one MP3 each.
public struct DiscoverRecord: Sendable, Equatable, Codable {
    public var summary: DiscoverSummary
    public var tracks: [DiscoverTrack]
    /// Path of the cover inside the item, nil when it has none.
    public var coverFileName: String?

    public init(summary: DiscoverSummary, tracks: [DiscoverTrack], coverFileName: String?) {
        self.summary = summary
        self.tracks = tracks
        self.coverFileName = coverFileName
    }

    /// What "Aggiungi alla libreria" downloads, without the cover.
    public var totalBytes: Int64 {
        return tracks.reduce(0) { (sum: Int64, track: DiscoverTrack) -> Int64 in sum + track.bytes }
    }

    /// nil when the length of a track is unknown.
    public var totalSeconds: Double? {
        var sum: Double = 0
        for track: DiscoverTrack in tracks {
            guard let seconds: Double = track.seconds else { return nil }
            sum += seconds
        }
        return sum
    }
}

/// Why a record is not shown.
public enum DiscoverRejection: Error, Sendable, Equatable, CaseIterable {
    case badID
    case noLicense
    case noTitle
    case noArtist
    /// Podcasts, radio shows, mixes of other people's music.
    case notARecord
    /// Huge collections and very long files.
    case tooLarge
    case noMP3
    /// Files whose names say nothing.
    case untitledTracks
}
