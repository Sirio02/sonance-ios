import Foundation
import SonanceCore
import SonanceData

/// A record the user adds to the library (slice 8.3, ADR 0053), as its folder `Library/Discover/<name>/` holds it: this file
/// (`record.json`, written first), its tracks as they arrive, the cover. The folder goes away when the tracks are in.
struct KeptRecord: Codable, Sendable, Equatable {
    static let fileName: String = "record.json"
    static let coverName: String = "cover.jpg"

    var record: DiscoverRecord
    /// The places in `record.tracks` that are to be added: the user may have the others already.
    var places: [Int]
    /// The user said yes to a cellular network.
    var allowsMetered: Bool

    /// The folder is that of a record still on its way.
    static func exists(in folder: URL) -> Bool {
        return FileManager.default.fileExists(
            atPath: folder.appending(path: fileName, directoryHint: .notDirectory).path(percentEncoded: false))
    }

    static func hasCover(in folder: URL) -> Bool {
        return FileManager.default.fileExists(atPath: coverURL(in: folder).path(percentEncoded: false))
    }

    /// Another one at every attempt: an import left over from an attempt that was given up never finds the files of the next.
    static func newFolderName(recordID: String) -> String {
        return String(GuestFiles.hash(recordID + "\n" + UUID().uuidString).prefix(32))
    }

    static func read(from folder: URL) -> KeptRecord? {
        guard let data: Data = try? Data(contentsOf: folder.appending(path: fileName, directoryHint: .notDirectory)),
            let kept: KeptRecord = try? JSONDecoder().decode(KeptRecord.self, from: data),
            !kept.places.isEmpty, kept.places.allSatisfy(kept.record.tracks.indices.contains)
        else { return nil }
        return kept
    }

    func write(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        LibraryLayout.excludeFromBackup(folder)
        try JSONEncoder().encode(self).write(
            to: folder.appending(path: KeptRecord.fileName, directoryHint: .notDirectory), options: .atomic)
    }

    func trackURL(_ place: Int, in folder: URL) -> URL {
        return folder.appending(path: "\(place).\(KeptRecord.fileExtension(of: record.tracks[place]))", directoryHint: .notDirectory)
    }

    /// The import calls a file "<place>/<its name on the site>" (`DiscoverImportSource.listFiles`).
    func place(ofImportPath path: String) -> Int? {
        guard let first: Substring = path.split(separator: "/", omittingEmptySubsequences: true).first,
            let place: Int = Int(first), places.contains(place) else { return nil }
        return place
    }

    static func coverURL(in folder: URL) -> URL {
        return folder.appending(path: coverName, directoryHint: .notDirectory)
    }

    func hasTrack(_ place: Int, in folder: URL) -> Bool {
        return FileManager.default.fileExists(atPath: trackURL(place, in: folder).path(percentEncoded: false))
    }

    private static func fileExtension(of track: DiscoverTrack) -> String {
        let found: String = ImportCandidate.fileExtension(of: track.fileName) ?? ""
        return ImportCandidate.audioExtensions.contains(found) ? found : "mp3"
    }
}

/// What the page of a record says about one of its files: it wins over the tags, which are often missing or careless.
struct ImportRecordFacts: Sendable {
    let title: String
    let artist: String
    let album: String
    let albumArtist: String
    let number: Int
    let year: Int?
    let cover: TagArtwork?
    let origin: TrackOrigin

    /// Genre, gain, identifiers and picture stay those of the file.
    func applied(to tags: TagSet) -> TagSet {
        var result: TagSet = tags
        result.title = title
        result.artist = artist
        result.album = album
        result.albumArtist = albumArtist
        result.trackNumber = number
        result.trackTotal = nil
        result.discNumber = nil
        result.discTotal = nil
        result.year = year ?? tags.year
        result.artwork = tags.artwork ?? cover
        return result
    }
}

/// The folder of a downloaded record. Its files are listed as "<place>/<name on the site>", so one that fails keeps a name
/// that says something. The folder goes when the batch ends, not file by file.
struct DiscoverImportSource: ImportSource {
    let folder: URL
    let kept: KeptRecord

    init?(folder: URL) {
        guard let kept: KeptRecord = KeptRecord.read(from: folder) else { return nil }
        self.folder = folder
        self.kept = kept
    }

    /// nil when the folder is gone: the batch comes from a backup, or its end was cut short.
    static func resume(bookmark: Data?, root: URL) -> DiscoverImportSource? {
        guard let data: Data = bookmark, let name: String = String(data: data, encoding: .utf8), Hex.isLowercaseHex(name)
        else { return nil }
        return DiscoverImportSource(folder: root.appending(path: name, directoryHint: .isDirectory))
    }

    var kind: ImportSourceKind { return .discover }
    /// The user gave the record up while its import was only suspended.
    var isGone: Bool { return !KeptRecord.exists(in: folder) }
    var excludedTopLevelFolders: [String] { return [] }
    func shouldDiscardOriginal(at url: URL, failed: Bool) -> Bool { return false }
    func openAccess() -> ImportAccess { return ImportAccess(startedURLs: []) }
    func makeBookmark() -> Data? { return Data(folder.lastPathComponent.utf8) }

    func listFiles() throws -> ImportFileList {
        let files: [ImportListedFile] = kept.places.compactMap { (place: Int) -> ImportListedFile? in
            let url: URL = kept.trackURL(place, in: folder)
            guard let size: Int = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
            return ImportListedFile(relativePath: "\(place)/\(shownName(place))", byteSize: Int64(size))
        }
        return ImportFileList(files: files, deferred: 0)
    }

    func fileURL(forRelativePath relativePath: String) -> URL? {
        return kept.place(ofImportPath: relativePath).map { (place: Int) -> URL in kept.trackURL(place, in: folder) }
    }

    func recordFacts(forRelativePath relativePath: String) -> ImportRecordFacts? {
        guard let place: Int = kept.place(ofImportPath: relativePath) else { return nil }
        let summary: DiscoverSummary = kept.record.summary
        let track: DiscoverTrack = kept.record.tracks[place]
        let cover: TagArtwork? = (try? Data(contentsOf: KeptRecord.coverURL(in: folder))).map { (data: Data) -> TagArtwork in
            TagArtwork(bytes: [UInt8](data), mimeType: "image/jpeg", pictureType: 3)
        }
        return ImportRecordFacts(
            title: track.title, artist: track.artist, album: summary.title, albumArtist: summary.artist,
            number: track.number, year: summary.year, cover: cover,
            origin: TrackOrigin(
                itemID: summary.id, fileName: track.fileName, author: summary.artist, licenseURL: summary.license.url))
    }

    func finish() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The last part of the name on the site, when the import would take it.
    private func shownName(_ place: Int) -> String {
        let name: String = ImportPath.fileName(of: kept.record.tracks[place].fileName)
        if case .audio = ImportCandidate.classify(relativePath: name) { return name }
        return kept.trackURL(place, in: folder).lastPathComponent
    }
}
