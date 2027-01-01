import CryptoKit
import Foundation
import SonanceCore
import SonanceData
import SonanceServices
import UIKit

/// The album page's door to the catalog (slice 6.1, ADR 0045): asks for the tracklist of one album while its page is
/// open and keeps the answer in the library. It shares the recognizer's provider queue, so the spacing between two
/// requests to MusicBrainz holds whoever asks. Logs carry counts only, never a name.
@MainActor
final class AlbumCatalog {
    static let shared: AlbumCatalog = AlbumCatalog()

    private var store: LibraryStore? = nil
    private var provider: AlbumCatalogProvider? = nil

    /// Called once, when the library is open.
    func configure(store: LibraryStore, queue: ProviderQueue) {
        self.store = store
        self.provider = AlbumCatalogProvider(queue: queue)
    }

    /// The online switches allow a lookup now.
    var isAvailable: Bool {
        return provider != nil && RecognitionSettings.current().canRecognize && !RestoreGate.isPending
    }

    /// "Scegli la copertina": saves the framed picture as the album's cover, as the import saves one (`Covers/`, at
    /// most 600 px, the image's hash in the name) and presses the record in its colours. False when it could not be
    /// saved. A new name, so no cached thumbnail of the old cover shows; the old file goes at a later launch with the
    /// others nothing points at (a backup may be copying it now). Recognition leaves an album with a cover alone.
    func chooseCover(_ image: UIImage, square: PhotoCrop.Square, albumID: Int64) async -> Bool {
        if LibraryDemo.mode != nil { return true }
        guard let store: LibraryStore = store, let layout: LibraryLayout = LibraryLayout.current,
            !RestoreGate.isPending, let jpeg: Data = await AlbumCatalog.coverJPEG(image, square: square),
            let info: AlbumCoverInfo = try? await store.albumCoverInfo(albumID: albumID)
        else { return false }
        let digest: String = SHA256.hash(data: jpeg).prefix(6).map { (byte: UInt8) -> String in
            String(format: "%02x", byte)
        }.joined()
        let fileName: String = "\(albumID)-\(digest)-u.jpg"
        guard await AlbumCatalog.write(jpeg, fileName: fileName, layout: layout) else {
            DiagLog.log("album: own cover not written")
            return false
        }
        let palette: PressingPalette? = await ImportWorker.palette(fromCover: [UInt8](jpeg))
        // A restore may have started meanwhile: the database is about to be replaced.
        if RestoreGate.isPending { return false }
        do {
            try await store.setAlbumCover(albumID: albumID, fileName: fileName)
        } catch {
            // The same picture chosen again has the same name: that file is in use.
            if info.coverFile != fileName { try? FileManager.default.removeItem(at: layout.coverURL(fileName: fileName)) }
            DiagLog.log("album: own cover not stored")
            return false
        }
        // Without it the colours of the old cover would stay; nil is computed again at the next play.
        try? await store.setPalette(albumID: albumID, palette)
        DiagLog.log("album: own cover stored")
        // The lists, this page, and through `onChange` the player's rows, the disc and the lock screen.
        LibraryHost.shared.noteChange()
        return true
    }

    @concurrent nonisolated private static func coverJPEG(_ image: UIImage, square: PhotoCrop.Square) async -> Data? {
        guard let framed: Data = ArtistPhotoFile.jpeg(image, square: square) else { return nil }
        return await ImportWorker.coverJPEG(fromCover: [UInt8](framed))
    }

    @concurrent nonisolated private static func write(
        _ jpeg: Data, fileName: String, layout: LibraryLayout
    ) async -> Bool {
        layout.prepareCoversDirectory()
        let url: URL = layout.coverURL(fileName: fileName)
        do {
            try jpeg.write(to: url, options: .atomic)
        } catch {
            return false
        }
        LibraryLayout.excludeFromBackup(url)
        return true
    }

    /// Looks the album up; `stored` when the page should be read again. Cancelled with the page's task: nothing
    /// is written then.
    func refresh(albumID: Int64) async -> PageAnswer {
        let askedAt: Int64 = LibraryClock.nowMilliseconds()  // before the tracks are read: a later change asks again
        guard isAvailable, let store: LibraryStore = store, let provider: AlbumCatalogProvider = provider,
            let album: AlbumRecord = try? await store.album(id: albumID),
            let records: [TrackRecord] = try? await store.tracks(albumID: albumID)
        else { return .nothing }
        let outcome: AlbumLookupOutcome = await provider.lookup(
            releaseGroupID: album.mbid, title: album.title, artist: album.albumArtistName,
            owned: records.map { (record: TrackRecord) -> OwnedTrack in OwnedTrack(record) }, priority: .visible)
        // A restore may have started meanwhile: the database is about to be replaced.
        if Task.isCancelled || RestoreGate.isPending { return .nothing }
        do {
            switch outcome {
            case .found(let group, let edition):
                let stored: Bool = try await store.storeTracklist(
                    albumID: albumID, releaseGroupMBID: group, edition: edition, askedAt: askedAt)
                DiagLog.log("album: tracklist tracks=\(edition.tracks.count) owned=\(records.count) stored=\(stored)")
                return .stored
            case .notFound:
                DiagLog.log("album: no tracklist")
                _ = try await store.storeTracklistMiss(
                    albumID: albumID, releaseGroupMBID: album.mbid, askedAt: askedAt)
                return .stored
            case .retryLater:
                DiagLog.log("album: tracklist later online=\(Connectivity.shared.isOnline)")
                return .later
            }
        } catch {
            DiagLog.log("album: tracklist write failed")
            return .nothing
        }
    }
}
