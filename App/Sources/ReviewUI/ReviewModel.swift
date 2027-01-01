import Foundation
import Observation
import SonanceCore
import SonanceData

/// One row of "Da rivedere": the few fields the review screens need (a `TrackRecord` cannot be built outside the
/// data module, so demo data goes through this type too).
struct ReviewItem: Identifiable, Equatable, Sendable {
    let id: Int64
    let title: String
    let artist: String?
    let album: String?
    /// The original file name (shown on screen only, never logged).
    let fileName: String?
    let durationMs: Int?
    let recognition: RecognitionState
    /// "Remix", "Live": a new lookup asks for it too.
    var version: String? = nil

    init(_ track: TrackRecord) {
        id = track.id
        title = track.title
        artist = track.artists.first?.name
        album = track.albumTitle
        fileName = track.sourceName
        durationMs = track.durationMs
        recognition = track.recognition
        version = track.version
    }

    init(id: Int64, title: String, artist: String?, album: String?, fileName: String?, durationMs: Int?,
         recognition: RecognitionState) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.fileName = fileName
        self.durationMs = durationMs
        self.recognition = recognition
    }
}

/// What the review UI reads (slice 4.3c): the live `RecognitionCoordinator`, or fixed invented data when the launch
/// argument `-review.demo 1` is present (UI tests only; no store is touched and every action just succeeds).
@MainActor
@Observable
final class ReviewModel {
    static let demoKey: String = "review.demo"
    static let shared: ReviewModel = ReviewModel()

    private let coordinator: RecognitionCoordinator = RecognitionCoordinator.shared
    let isDemo: Bool

    init() {
        isDemo = UserDefaults.standard.bool(forKey: ReviewModel.demoKey)
    }

    /// Tracks waiting for a decision (the Home row shows it when above 0).
    var reviewCount: Int {
        if isDemo { return Self.demoItems.count }
        return coordinator.reviewCount
    }

    func items() async -> [ReviewItem] {
        if isDemo { return Self.demoItems }
        let tracks: [TrackRecord] = await coordinator.reviewItems(limit: 200)
        return tracks.map { (track: TrackRecord) -> ReviewItem in ReviewItem(track) }
    }

    func candidates(trackID: Int64) async -> [StoredCandidate] {
        if isDemo { return trackID == 1 ? Self.demoCandidates : [] }
        return await coordinator.candidates(trackID: trackID)
    }

    func confirm(trackID: Int64, candidate: StoredCandidate, remember: Bool) async -> Bool {
        if isDemo { return true }
        return await coordinator.confirm(trackID: trackID, candidate: candidate, remember: remember)
    }

    func edit(trackID: Int64, artist: String, title: String, album: String?, remember: Bool) async -> Bool {
        if isDemo { return true }
        return await coordinator.edit(trackID: trackID, artist: artist, title: title, album: album, remember: remember)
    }

    func folderSiblingCount(trackID: Int64) async -> Int {
        if isDemo { return trackID == 1 ? 4 : 0 }
        return await coordinator.folderSiblingCount(trackID: trackID)
    }

    func applyToFolder(trackID: Int64, artist: String, title: String, album: String?) async -> Int {
        if isDemo { return 4 }
        return await coordinator.applyToFolder(trackID: trackID, artist: artist, title: title, album: album)
    }

    // MARK: - Demo data (invented)

    private static let demoItems: [ReviewItem] = [
        ReviewItem(
            id: 1, title: "Notte sul lago", artist: nil, album: nil, fileName: "Aurora Verdi - Notte sul lago (demo).m4a",
            durationMs: 214_000, recognition: .toVerify(score: 0.72, source: "mb_s")),
        ReviewItem(
            id: 2, title: "traccia-prova-07", artist: nil, album: nil, fileName: "traccia-prova-07.mp3",
            durationMs: 187_500, recognition: .inbox(reason: .noMatch)),
        ReviewItem(
            id: 3, title: "Registrazione di esempio con un titolo molto lungo da mandare a capo", artist: nil,
            album: nil, fileName: "esempio_registrazione_con_un_nome_di_file_molto_lungo_inventato_per_la_prova.flac",
            durationMs: 305_000, recognition: .inbox(reason: .lowConfidence)),
    ]

    private static let demoCandidates: [StoredCandidate] = [
        StoredCandidate(
            rank: 0, source: "mb_s", title: "Notte sul lago", artist: "Aurora Verdi", allArtists: ["Aurora Verdi"],
            album: "Acque ferme", year: 2011, lengthMs: 213_000, score: 0.72),
        StoredCandidate(
            rank: 1, source: "mb_f", title: "Notte sul lago (versione radio)", artist: "Aurora Verdi",
            allArtists: ["Aurora Verdi"], album: "Raccolta immaginaria", year: 2015, lengthMs: 198_000, score: 0.61),
        StoredCandidate(
            rank: 2, source: "it", title: "Notte sul lago", artist: "Coro dei Prati", allArtists: ["Coro dei Prati"],
            album: nil, year: nil, lengthMs: nil, score: 0.55),
    ]
}
