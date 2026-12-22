import SonanceCore
import SonanceData
import SonanceServices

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
