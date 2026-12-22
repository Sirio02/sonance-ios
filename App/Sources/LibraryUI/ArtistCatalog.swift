import Foundation
import SonanceCore
import SonanceData
import SonanceServices

/// An artist's photo as the page shows it.
struct ArtistPhoto: Sendable, Equatable {
    /// File name in `Artists/`.
    let fileName: String
    let author: String?
    let license: String?
    /// The photo's page on Wikimedia Commons.
    let page: URL?
}

/// The artist page's door to Wikimedia (slice 6.2, ADR 0045): looks for the photo of one artist while its page is open
/// and keeps the answer in the library. Same queue as the recognizer. Logs carry counts only, never a name.
@MainActor
final class ArtistCatalog {
    static let shared: ArtistCatalog = ArtistCatalog()

    /// Photo files start with this: `CoverImage` tells them from the covers by it.
    nonisolated static let filePrefix: String = "artist-"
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
            guard let kept: Set<String> = try? await store.artistImageFiles() else { return }
            let removed: Int = layout.pruneArtistImages(keeping: kept)
            if removed > 0 { DiagLog.log("artists: photos pruned=\(removed)") }
        }
    }

    nonisolated static func fileExists(_ fileName: String) -> Bool {
        guard let layout: LibraryLayout = LibraryLayout.current else { return false }
        return FileManager.default.fileExists(
            atPath: layout.artistImageURL(fileName: fileName).path(percentEncoded: false))
    }

    /// Looks for the photo if it is time to; the library screens reload when there is a new one. Cancelled with the
    /// page's task: nothing is written then.
    func refresh(artistID: Int64) async {
        let askedAt: Int64 = LibraryClock.nowMilliseconds()  // before the evidence is read: a later change asks again
        guard LibraryDemo.mode == nil, RecognitionSettings.current().useArtistImages, !RestoreGate.isPending,
            let store: LibraryStore = store, let provider: ArtistImageProvider = provider,
            let layout: LibraryLayout = layout, let artist: ArtistRecord = try? await store.artist(id: artistID),
            let evidence: ArtistEvidence = try? await store.artistEvidence(
                artistID: artistID, limit: ArtistCatalog.evidenceLimit)
        else { return }
        let known: ArtistImageRecord? = try? await store.artistImage(artistID: artistID)
        let fileExists: Bool = known?.fileName.map(ArtistCatalog.fileExists) ?? false
        guard ArtistImageRules.needsLookup(
            answer: known.map { (record: ArtistImageRecord) -> ArtistImageRules.Answer in
                ArtistCatalog.answer(record, fileExists: fileExists)
            }, askedAt: known?.askedAt, evidenceChangedAt: evidence.changedAt, now: askedAt)
        else { return }
        let outcome: ArtistImageOutcome = await provider.lookup(
            name: artist.name, recordings: evidence.recordings, releaseGroups: evidence.releaseGroups,
            priority: .visible)
        // A restore may have started meanwhile: the database is about to be replaced.
        if Task.isCancelled || RestoreGate.isPending { return }
        let record: ArtistImageRecord
        switch outcome {
        case .retryLater:
            DiagLog.log("artist: photo later")
            return
        case .unidentified: record = ArtistImageRecord(artistMBID: nil, askedAt: askedAt)
        case .noImage(let mbid): record = ArtistImageRecord(artistMBID: mbid, askedAt: askedAt)
        case .found(let image):
            let fileName: String = "\(ArtistCatalog.filePrefix)\(image.artistID)-\(askedAt).jpg"
            guard await ArtistCatalog.save(image.data, fileName: fileName, layout: layout) else {
                DiagLog.log("artist: photo not readable")
                return
            }
            record = ArtistImageRecord(
                artistMBID: image.artistID, fileName: fileName, author: image.author, license: image.license,
                pageURL: image.pageURL, askedAt: askedAt)
        }
        do {
            try await store.storeArtistImage(artistID: artistID, record, keepingPhoto: fileExists)
            DiagLog.log("artist: photo=\(record.fileName != nil) identified=\(record.artistMBID != nil)")
            if record.fileName != nil { LibraryHost.shared.noteChange() }
            await refreshSummary()
        } catch {
            DiagLog.log("artist: photo write failed")
        }
    }

    nonisolated static func answer(_ record: ArtistImageRecord, fileExists: Bool) -> ArtistImageRules.Answer {
        if record.fileName != nil { return .found(fileExists: fileExists) }
        return record.artistMBID == nil ? .unidentified : .noImage
    }

    /// Re-encodes the photo (so it is one the device can read) and writes it; false when it cannot.
    @concurrent nonisolated private static func save(_ data: Data, fileName: String, layout: LibraryLayout) async -> Bool {
        guard let jpeg: Data = ImportCover.jpeg(from: [UInt8](data), side: 960, quality: 0.85) else { return false }
        layout.prepareArtistsDirectory()
        do {
            try jpeg.write(to: layout.artistImageURL(fileName: fileName), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func refreshSummary() async {
        guard let counts: ArtistImageCounts = try? await store?.artistImageCounts() else { return }
        summary = "Foto artisti: \(counts.asked) cercati · \(counts.found) con foto · \(counts.unidentified) non identificati"
    }
}
