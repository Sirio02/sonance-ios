import Foundation
import SonanceCore
import SonanceData
import SonanceServices
import UIKit

/// An artist's photo as the page shows it.
struct ArtistPhoto: Sendable, Equatable {
    /// File name in `Artists/`, or in `Covers/` for the user's own.
    let fileName: String
    let author: String?
    let license: String?
    /// The photo's page on Wikimedia Commons.
    let page: URL?
    /// Chosen from the phone: no credits.
    var isOwn: Bool = false
}

/// The artist page's door to Wikimedia (slice 6.2, ADR 0045): looks for the photo of one artist while its page is open
/// and keeps the answer in the library. Same queue as the recognizer. Logs carry counts only, never a name.
@MainActor
final class ArtistCatalog {
    static let shared: ArtistCatalog = ArtistCatalog()

    /// Photo files start with this: `CoverImage` tells them from the covers by it.
    nonisolated static let filePrefix: String = "artist-"
    /// The user's pictures, in `Covers/`.
    nonisolated static let ownPrefix: String = "own-artist-"
    /// Recordings and albums asked about, at most, to find out who the artist is.
    private static let evidenceLimit: Int = 3

    private var store: LibraryStore? = nil
    private var provider: ArtistImageProvider? = nil
    private var layout: LibraryLayout? = nil
    /// The Diagnostics line.
    private(set) var summary: String = "Foto artisti: –"

    /// Called once, when the library is open.
    func configure(store: LibraryStore, queue: ProviderQueue, layout: LibraryLayout) {
        self.store = store
        self.provider = ArtistImageProvider(queue: queue)
        self.layout = layout
        Task { await refreshSummary() }
        // Photos of artists that are gone, or replaced by a newer one; off the main actor.
        Task.detached(priority: .utility) {
            await ArtistCatalog.dropLostPhotos(store: store)
            guard let kept: Set<String> = try? await store.artistImageFiles() else { return }
            let removed: Int = layout.pruneArtistImages(keeping: kept)
            if removed > 0 { DiagLog.log("artists: photos pruned=\(removed)") }
        }
    }

    /// A phone restored from iCloud has the database but not the covers: a chosen picture that is gone is no choice.
    nonisolated private static func dropLostPhotos(store: LibraryStore) async {
        guard !RestoreGate.isPending, let files: [String] = try? await store.ownArtistPhotoFiles() else { return }
        let lost: [String] = files.filter { (name: String) -> Bool in !fileExists(name) }
        guard !lost.isEmpty, let dropped: Int = try? await store.dropOwnArtistPhotos(fileNames: lost), dropped > 0 else { return }
        DiagLog.log("artists: own photos lost=\(dropped)")
        await MainActor.run { LibraryHost.shared.noteChange() }
    }

    nonisolated static func fileExists(_ fileName: String) -> Bool {
        guard let layout: LibraryLayout = LibraryLayout.current else { return false }
        return FileManager.default.fileExists(
            atPath: layout.pictureURL(fileName: fileName).path(percentEncoded: false))
    }

    /// Looks for the photo if it is time to; the library screens reload when there is a new one. Cancelled with the
    /// page's task: nothing is written then.
    func refresh(artistID: Int64) async -> PageAnswer {
        let askedAt: Int64 = LibraryClock.nowMilliseconds()  // before the evidence is read: a later change asks again
        guard LibraryDemo.mode == nil, RecognitionSettings.current().useArtistImages, !RestoreGate.isPending,
            let store: LibraryStore = store, let provider: ArtistImageProvider = provider,
            let layout: LibraryLayout = layout, let artist: ArtistRecord = try? await store.artist(id: artistID),
            let evidence: ArtistEvidence = try? await store.artistEvidence(
                artistID: artistID, limit: ArtistCatalog.evidenceLimit)
        else { return .nothing }
        // The user's word is enough: nothing is asked.
        let chosen: ArtistPhotoChoice? = try? await store.artistPhotoChoice(artistID: artistID)
        if chosen != nil { return .nothing }
        let known: ArtistImageRecord? = try? await store.artistImage(artistID: artistID)
        let fileExists: Bool = known?.fileName.map(ArtistCatalog.fileExists) ?? false
        if evidence.changedAt == nil {
            // The match that gave the photo was corrected away: nothing says whose photo it is any more.
            if known?.fileName != nil {
                return await keep(ArtistImageRecord(artistMBID: nil, askedAt: askedAt), of: artistID, had: known)
            }
            return .nothing
        }
        let need: ArtistImageRules.Need = ArtistImageRules.need(
            answer: known.map { (record: ArtistImageRecord) -> ArtistImageRules.Answer in
                ArtistCatalog.answer(record, fileExists: fileExists)
            }, askedAt: known?.askedAt, identifiedAt: known?.identifiedAt, evidenceChangedAt: evidence.changedAt,
            now: askedAt)
        if need == .nothing { return .nothing }
        let outcome: ArtistImageOutcome = await provider.lookup(
            name: artist.name, recordings: evidence.recordings, releaseGroups: evidence.releaseGroups,
            known: need == .identity ? known?.artistMBID : nil, priority: .visible)
        // A restore may have started meanwhile: the database is about to be replaced.
        if Task.isCancelled || RestoreGate.isPending { return .nothing }
        let record: ArtistImageRecord
        switch outcome {
        case .retryLater:
            DiagLog.log("artist: photo later online=\(Connectivity.shared.isOnline)")
            return .later
        case .same:
            try? await store.noteArtistIdentified(artistID: artistID, at: askedAt)
            return .nothing
        case .unidentified: record = ArtistImageRecord(artistMBID: nil, askedAt: askedAt)
        case .noImage(let mbid): record = ArtistImageRecord(artistMBID: mbid, askedAt: askedAt)
        case .found(let image):
            let fileName: String = "\(ArtistCatalog.filePrefix)\(image.artistID)-\(askedAt).jpg"
            switch await ArtistCatalog.save(image.data, fileName: fileName, layout: layout) {
            case .saved:
                record = ArtistImageRecord(
                    artistMBID: image.artistID, fileName: fileName, author: image.author, license: image.license,
                    pageURL: image.pageURL, askedAt: askedAt)
            case .notAPicture:
                // Remembered as a miss: the same bytes would come at every opening.
                DiagLog.log("artist: photo not readable")
                record = ArtistImageRecord(artistMBID: image.artistID, askedAt: askedAt)
            case .notWritten:
                DiagLog.log("artist: photo file not written")
                return .nothing
            }
        }
        return await keep(record, of: artistID, had: known, fileExists: fileExists)
    }

    // MARK: - The user's choice (ADR 0045 #7)

    /// Saves the framed picture as this artist's photo. False when it could not be saved. The file it replaces goes at
    /// the next launch (a backup may be copying it now).
    func choose(_ image: UIImage, square: PhotoCrop.Square, artistID: Int64) async -> Bool {
        if LibraryDemo.mode != nil { return true }
        guard let layout: LibraryLayout = layout, !RestoreGate.isPending else { return false }
        let fileName: String = "\(ArtistCatalog.ownPrefix)\(artistID)-\(LibraryClock.nowMilliseconds()).jpg"
        guard await ArtistCatalog.write(image, square: square, fileName: fileName, layout: layout) else {
            DiagLog.log("artist: own photo not written")
            return false
        }
        return await setChoice(.own(fileName: fileName), artistID: artistID)
    }

    @discardableResult
    func setChoice(_ choice: ArtistPhotoChoice?, artistID: Int64) async -> Bool {
        guard let store: LibraryStore = store, !RestoreGate.isPending else { return false }
        let done: Bool = (try? await store.setArtistPhotoChoice(
            artistID: artistID, choice, at: LibraryClock.nowMilliseconds())) ?? false
        DiagLog.log("artist: own photo choice stored=\(done)")
        if done { LibraryHost.shared.noteChange() }
        await refreshSummary()
        return done
    }

    @concurrent nonisolated private static func write(
        _ image: UIImage, square: PhotoCrop.Square, fileName: String, layout: LibraryLayout
    ) async -> Bool {
        guard let jpeg: Data = ArtistPhotoFile.jpeg(image, square: square) else { return false }
        layout.prepareCoversDirectory()
        do {
            try jpeg.write(to: layout.coverURL(fileName: fileName), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func keep(
        _ record: ArtistImageRecord, of artistID: Int64, had known: ArtistImageRecord?, fileExists: Bool = false
    ) async -> PageAnswer {
        guard let store: LibraryStore = store else { return .nothing }
        do {
            try await store.storeArtistImage(artistID: artistID, record, keepingPhoto: fileExists)
            DiagLog.log("artist: photo=\(record.fileName != nil) identified=\(record.artistMBID != nil)")
            // A new photo, or one that went away.
            if record.fileName != nil || known?.fileName != nil { LibraryHost.shared.noteChange() }
            await refreshSummary()
            return .stored
        } catch {
            DiagLog.log("artist: photo write failed")
            return .nothing
        }
    }

    nonisolated static func answer(_ record: ArtistImageRecord, fileExists: Bool) -> ArtistImageRules.Answer {
        if record.fileName != nil { return .found(fileExists: fileExists) }
        return record.artistMBID == nil ? .unidentified : .noImage
    }

    private enum Saving: Sendable {
        case saved
        case notAPicture
        case notWritten
    }

    /// Re-encodes the photo (so it is one the device can read) and writes it.
    @concurrent nonisolated private static func save(
        _ data: Data, fileName: String, layout: LibraryLayout
    ) async -> Saving {
        guard let jpeg: Data = ImportCover.jpeg(from: [UInt8](data), side: 960, quality: 0.85) else { return .notAPicture }
        layout.prepareArtistsDirectory()
        do {
            try jpeg.write(to: layout.artistImageURL(fileName: fileName), options: .atomic)
            return .saved
        } catch {
            return .notWritten
        }
    }

    private func refreshSummary() async {
        guard let store: LibraryStore = store, let counts: ArtistImageCounts = try? await store.artistImageCounts()
        else { return }
        let own: Int = (try? await store.ownArtistPhotoFiles().count) ?? 0
        summary = "Foto artisti: \(counts.asked) cercati · \(counts.found) con foto · \(counts.unidentified) non identificati · \(own) dal telefono"
    }
}
